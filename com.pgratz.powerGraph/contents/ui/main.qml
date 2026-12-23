import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.plasma5support as PlasmaSupport
import org.kde.kirigami as Kirigami

PlasmoidItem {
    id: root

    width: 160
    height: 40
    Layout.preferredWidth: 160
    Layout.preferredHeight: 40

    property var history: []
    property int maxHistory: Plasmoid.configuration.historyLength
    property double currentPower: 0.0
    property bool isCharging: false
    // True once the first status sample has arrived; power samples are
    // dropped until then so the first points can't be mis-signed.
    property bool statusKnown: false
    // Raw sysfs status ("Charging", "Discharging", "Not charging", "Full",
    // "Unknown") and when it last changed; the time estimate's averaging
    // window never reaches back past a status change.
    property string batteryStatus: ""
    property double statusSince: 0

    // Battery energy in Wh from energy_now/energy_full, or charge × voltage
    // on batteries that only report charge. 0 until the first reading.
    property double energyNowWh: 0
    property double energyFullWh: 0

    // Longer buffer backing the history window; entries are
    // {t: epoch-ms, w: watts, p: [{n: name, c: share}, …], u: cores}. p lists
    // the top CPU consumers over the preceding sample interval (c = share of
    // all CPU time used) and u is the whole-system CPU load in busy cores;
    // p is empty and u is 0 when process annotation is off or no delta exists yet.
    property var fullHistory: []
    readonly property int fullHistoryMax: 3600

    // Process annotation state: the previous {pid: {k: ticks, n: name}}
    // snapshot with its wall-clock time, and the result of the last delta.
    property var prevProcTicks: ({})
    property double prevProcTime: 0
    property var topProcs: []
    property double cpuLoad: 0
    readonly property int topProcCount: 3

    // HistoryWindow.qml lives outside the plasmoid item tree and cannot use the
    // Plasmoid attached property, so the config it needs is re-exposed here.
    readonly property bool showStatsBar: Plasmoid.configuration.showStatsTable
    readonly property bool annotateProcesses: Plasmoid.configuration.annotateProcesses
    readonly property int savedWindowWidth: Plasmoid.configuration.windowWidth
    readonly property int savedWindowHeight: Plasmoid.configuration.windowHeight

    function saveWindowSize(w, h) {
        Plasmoid.configuration.windowWidth = w
        Plasmoid.configuration.windowHeight = h
    }

    // Time-to-empty / time-to-full estimate. The power is a moving average of
    // the samples from the last estimateWindowMinutes, cut off at the last
    // status change so a fresh plug-in doesn't average charging against
    // discharging samples. Only computed while actually charging or
    // discharging ("Full" / "Not charging" mean AC is carrying the load).
    readonly property bool showTimeEstimate: Plasmoid.configuration.showTimeEstimate
    readonly property int estimateWindowMinutes: Plasmoid.configuration.estimateWindowMinutes
    readonly property int estimateMinSamples: 3
    property double estimateAvgW: 0     // signed like the samples
    property int estimateSamples: 0

    function updateEstimateAverage() {
        var fh = fullHistory
        var cutoff = Math.max(Date.now() - estimateWindowMinutes * 60000, statusSince)
        var sum = 0
        var n = 0
        for (var i = fh.length - 1; i >= 0 && fh[i].t >= cutoff; i--) {
            sum += fh[i].w
            n++
        }
        estimateSamples = n
        estimateAvgW = n > 0 ? sum / n : 0
    }

    onEstimateWindowMinutesChanged: updateEstimateAverage()

    // Charging taper, ballpark Li-ion model. The charger holds the current
    // constant until the cell hits its voltage limit (the knee), then holds
    // the voltage and lets the current decay about exponentially until it
    // falls to ~C/20, where charging stops. A higher current reaches the
    // voltage limit at a lower state of charge (I·R drop), so the knee moves
    // down with the C-rate: ~90 % for a slow charger, ~75 % at 1C.
    // In the tail the energy still to go and the power decay with the same
    // time constant, so τ = remaining / power and the time left is
    // τ·ln(power / cutoff). Powers measured inside the tail are already
    // decayed, so that formula applies to them directly.
    readonly property double chargeCutoffC: 0.05
    readonly property double chargeTaperStart: {
        var c = energyFullWh > 0 ? Math.abs(estimateAvgW) / energyFullWh : 0
        return Math.min(0.9, Math.max(0.7, 0.95 - 0.2 * c))
    }

    function chargeTimeSec(soc, p) {
        var E = energyFullWh
        var t = 0
        if (soc < chargeTaperStart) {
            t += (chargeTaperStart - soc) * E / p
            soc = chargeTaperStart
        }
        var pCut = chargeCutoffC * E
        if (p > pCut) t += (1 - soc) * E / p * Math.log(p / pCut)
        return t * 3600
    }

    // Seconds until empty (discharging) or full (charging); -1 when no
    // estimate can be made. Below 0.5 W the battery is effectively idle and
    // the result would be nonsense.
    readonly property double timeEstimateSec: {
        if (energyFullWh <= 0 || estimateSamples < estimateMinSamples) return -1
        var a = estimateAvgW
        if (Math.abs(a) < 0.5) return -1
        if (batteryStatus === "Charging") {
            return a < 0 ? chargeTimeSec(Math.min(1, energyNowWh / energyFullWh), -a) : -1
        }
        if (batteryStatus === "Discharging") {
            return a > 0 ? energyNowWh / a * 3600 : -1
        }
        return -1
    }

    // "3 h 12 min" / "12 min", or "3h12m" / "12m" when compact
    function fmtDuration(sec, compact) {
        var mins = Math.round(sec / 60)
        var h = Math.floor(mins / 60)
        var m = mins % 60
        if (compact) return h > 0 ? h + "h" + (m < 10 ? "0" : "") + m + "m" : m + "m"
        if (h > 0) return i18nc("hours and minutes", "%1 h %2 min", h, m)
        return mins > 0 ? i18n("%1 min", m) : i18n("< 1 min")
    }

    readonly property string timeEstimateLabel: timeEstimateSec < 0 ? ""
        : (isCharging ? i18n("Time to full: %1", fmtDuration(timeEstimateSec, false))
                      : i18n("Time to empty: %1", fmtDuration(timeEstimateSec, false)))

    toolTipMainText: {
        var w = Math.abs(currentPower).toFixed(1)
        switch (batteryStatus) {
        case "Charging": return i18n("Charging at %1 W", w)
        case "Discharging": return i18n("Discharging at %1 W", w)
        case "Full": return i18n("Battery full")
        case "Not charging": return i18n("On AC power, not charging")
        default: return i18n("%1 W", w)
        }
    }
    toolTipSubText: {
        var lines = []
        if (energyFullWh > 0) {
            lines.push(i18n("Battery: %1% (%2 / %3 Wh)",
                Math.round(100 * energyNowWh / energyFullWh),
                energyNowWh.toFixed(1), energyFullWh.toFixed(1)))
        }
        if (timeEstimateLabel !== "") {
            lines.push(timeEstimateLabel)
            lines.push(i18n("based on a %1-minute average of %2 W",
                estimateWindowMinutes, Math.abs(estimateAvgW).toFixed(1)))
            if (isCharging) {
                lines.push(i18n("allowing for slower charging above %1%",
                    Math.round(100 * chargeTaperStart)))
            }
        }
        return lines.join("\n")
    }

    // Don't let a stale snapshot leak into samples taken after the user
    // turns annotation off (or into the first delta after turning it back on).
    onAnnotateProcessesChanged: {
        if (!annotateProcesses) {
            topProcs = []
            cpuLoad = 0
            prevProcTicks = {}
            prevProcTime = 0
        }
    }

    // On-disk log: samples are queued as CSV lines and appended to
    // ~/.local/share/powerGraph/power-YYYY-MM-DD.csv once a minute by a
    // one-shot executable DataSource (QML can't write files itself on Qt 6).
    // The batch travels base64-encoded so process names can't break quoting;
    // each flush command is unique, so the engine's source cache never
    // swallows one. Up to a minute of samples is lost on shutdown.
    readonly property bool logToDisk: Plasmoid.configuration.logToDisk
    readonly property string logHeader: "time,epoch_ms,watts,cpu_cores,proc1,share1,proc2,share2,proc3,share3"
    property var pendingLog: []   // [{day: "yyyy-MM-dd", line: "…"}]

    function csvField(s) {
        s = String(s)
        return /[",\n]/.test(s) ? "\"" + s.replace(/"/g, "\"\"") + "\"" : s
    }

    function csvLine(e) {
        var d = new Date(e.t)
        var cols = [Qt.formatDateTime(d, "yyyy-MM-dd HH:mm:ss"), e.t, e.w.toFixed(1), (e.u || 0).toFixed(2)]
        for (var i = 0; i < topProcCount; i++) {
            var p = e.p && e.p[i]
            cols.push(p ? csvField(p.n) : "")
            cols.push(p ? p.c.toFixed(3) : "")
        }
        return { day: Qt.formatDate(d, "yyyy-MM-dd"), line: cols.join(",") }
    }

    function flushLog() {
        if (pendingLog.length === 0) return
        var byDay = {}
        for (var i = 0; i < pendingLog.length; i++) {
            var e = pendingLog[i]
            if (!(e.day in byDay)) byDay[e.day] = []
            byDay[e.day].push(e.line)
        }
        pendingLog = []
        for (var day in byDay) {
            var b64 = Qt.btoa(byDay[day].join("\n") + "\n")
            logRunner.connectSource("bash -c 'd=\"$HOME/.local/share/powerGraph\"; mkdir -p \"$d\"; " +
                "f=\"$d/power-" + day + ".csv\"; [ -s \"$f\" ] || echo \"" + logHeader + "\" > \"$f\"; " +
                "echo " + b64 + " | base64 -d >> \"$f\"'")
        }
    }

    onLogToDiskChanged: if (!logToDisk) flushLog()

    Timer {
        interval: 60000
        repeat: true
        running: root.logToDisk
        onTriggered: root.flushLog()
    }

    PlasmaSupport.DataSource {
        id: logRunner
        engine: "executable"
        onNewData: (sourceName, data) => {
            if (data["exit code"] !== 0) {
                console.warn("powerGraph: log write failed:", data["stderr"])
            }
            disconnectSource(sourceName)
        }
    }

    // Keep the source permanently connected; the DataSource's own interval
    // property re-runs the command automatically — no disconnect/reconnect needed.
    // Shell prefix shared by the commands below: sets $d to the first
    // power supply of type Battery that is not a peripheral (scope=Device),
    // so BAT0, BAT1, qcom-battmgr-bat etc. all work. Exits 1 if none exists.
    readonly property string findBattery: "d=; for p in /sys/class/power_supply/*; do " +
        "[ \"$(cat \"$p/type\" 2>/dev/null)\" = Battery ] && " +
        "[ \"$(cat \"$p/scope\" 2>/dev/null)\" != Device ] && { d=$p; break; }; done; " +
        "[ -n \"$d\" ] || exit 1; "

    readonly property string powerCmd: "bash -c '" + findBattery + "f=$d/power_now; " +
        "if [ -r \"$f\" ] && [ -s \"$f\" ]; then " +
        "  awk \"{printf \\\"%.1f\\\", \\$1/1000000}\" \"$f\"; " +
        "else " +
        "  awk \"BEGIN{printf \\\"%.1f\\\", (" +
        "$(cat \"$d/current_now\") * " +
        "$(cat \"$d/voltage_now\")" +
        ") / 1000000000000}\"; " +
        "fi'"

    readonly property string statusCmd: "bash -c '" + findBattery + "cat \"$d/status\"'"

    // Prints "remaining full" in Wh. Batteries report either energy_* (µWh)
    // or charge_* (µAh); the latter is converted with the present voltage,
    // which is the same voltage the power reading uses, so the estimate
    // reduces to charge / current and the conversion error cancels.
    readonly property string energyCmd: "bash -c '" + findBattery +
        "if [ -r \"$d/energy_now\" ] && [ -r \"$d/energy_full\" ]; then " +
        "  awk \"BEGIN{printf \\\"%.3f %.3f\\\", " +
        "$(cat \"$d/energy_now\") / 1000000, $(cat \"$d/energy_full\") / 1000000}\"; " +
        "else " +
        "  v=$(cat \"$d/voltage_now\"); " +
        "  awk \"BEGIN{printf \\\"%.3f %.3f\\\", " +
        "$(cat \"$d/charge_now\") * $v / 1000000000000, $(cat \"$d/charge_full\") * $v / 1000000000000}\"; " +
        "fi'"

    // One pass over every /proc/<pid>/stat: prints "pid ticks comm" per
    // process, where ticks = utime + stime (fields 14 + 15, in CLK_TCK units,
    // 100 Hz). comm is taken from inside the parentheses so names with spaces
    // survive. The files go through cat rather than straight to awk because
    // gawk aborts on the first file it can't open, and processes routinely
    // exit between the glob and the read (this widget's own cat/bash
    // helpers, for one); cat just skips them. ~20 ms for ~500 processes.
    readonly property string procCmd: "bash -c 'cat /proc/[0-9]*/stat 2>/dev/null | " +
        "awk \"{ o=index(\\$0,\\\"(\\\"); i=index(\\$0,\\\")\\\"); " +
        "c=substr(\\$0,o+1,i-o-1); split(substr(\\$0,i+2),a,\\\" \\\"); " +
        "print \\$1, a[12]+a[13], c }\"'"

    PlasmaSupport.DataSource {
        id: powerRunner
        engine: "executable"
        connectedSources: [root.powerCmd]
        interval: Plasmoid.configuration.updateInterval * 1000

        onNewData: (sourceName, data) => {
            var watts = parseFloat(data["stdout"].trim())
            if (isNaN(watts)) return
            if (!root.statusKnown) return

            // Sign convention: discharge positive, charge negative. The
            // magnitude comes from sysfs (abs() because current_now is
            // signed on some drivers); the sign comes solely from the
            // status file.
            var signed = (root.isCharging ? -1 : 1) * Math.abs(watts)
            root.currentPower = signed
            var h = root.history.slice()
            h.push(signed)
            if (h.length > root.maxHistory) {
                h = h.slice(h.length - root.maxHistory)
            }
            root.history = h

            // Reassign (not push in place) so fullHistoryChanged fires for
            // the history window's bindings.
            var fh = root.fullHistory.slice()
            fh.push({ t: Date.now(), w: signed, p: root.topProcs, u: root.cpuLoad })
            if (fh.length > root.fullHistoryMax) {
                fh = fh.slice(fh.length - root.fullHistoryMax)
            }
            root.fullHistory = fh
            root.updateEstimateAverage()

            if (root.logToDisk) {
                var pl = root.pendingLog.slice()
                pl.push(root.csvLine(fh[fh.length - 1]))
                root.pendingLog = pl
            }

            canvas.requestPaint()
        }
    }

    // Always connected (not gated by showChargingStatus): the sign of every
    // sample depends on the charging state; the config only gates the ⚡ suffix.
    PlasmaSupport.DataSource {
        id: statusRunner
        engine: "executable"
        connectedSources: [root.statusCmd]
        interval: Plasmoid.configuration.updateInterval * 1000

        onNewData: (sourceName, data) => {
            var status = data["stdout"].trim()
            if (status !== root.batteryStatus) {
                root.batteryStatus = status
                root.statusSince = Date.now()
                root.updateEstimateAverage()
            }
            root.isCharging = (status === "Charging")
            root.statusKnown = true
        }
    }

    PlasmaSupport.DataSource {
        id: energyRunner
        engine: "executable"
        connectedSources: [root.energyCmd]
        interval: Plasmoid.configuration.updateInterval * 1000

        onNewData: (sourceName, data) => {
            var parts = data["stdout"].trim().split(" ")
            var now = parseFloat(parts[0])
            var full = parseFloat(parts[1])
            if (isNaN(now) || isNaN(full) || full <= 0) return
            root.energyNowWh = now
            root.energyFullWh = full
        }
    }

    // Top CPU consumers over each sample interval, as a proxy for what drove
    // the power draw (true per-process watts need root: RAPL counters and
    // powertop are root-only). Each run is diffed against the previous one in
    // JS, so no on-disk state. An empty connectedSources stops polling when
    // the option is off.
    PlasmaSupport.DataSource {
        id: procRunner
        engine: "executable"
        connectedSources: root.annotateProcesses ? [root.procCmd] : []
        interval: Plasmoid.configuration.updateInterval * 1000

        onNewData: (sourceName, data) => {
            var lines = data["stdout"].split("\n")
            var cur = {}
            for (var i = 0; i < lines.length; i++) {
                var line = lines[i]
                var sp = line.indexOf(" ")
                if (sp < 0) continue
                var sp2 = line.indexOf(" ", sp + 1)
                if (sp2 < 0) continue
                var ticks = parseInt(line.substring(sp + 1, sp2))
                if (isNaN(ticks)) continue
                cur[line.substring(0, sp)] = { k: ticks, n: line.substring(sp2 + 1) }
            }

            // Aggregate by name: several chrome/kworker processes would
            // otherwise fill the top slots and split the real total.
            var now = Date.now()
            var prev = root.prevProcTicks
            var byName = {}
            var total = 0
            for (var pid in cur) {
                if (!(pid in prev)) continue
                var d = cur[pid].k - prev[pid].k
                if (d <= 0) continue
                total += d
                byName[cur[pid].n] = (byName[cur[pid].n] || 0) + d
            }
            var deltas = []
            for (var name in byName) deltas.push({ n: name, d: byName[name] })
            deltas.sort(function(a, b) { return b.d - a.d })

            var top = []
            for (var j = 0; j < deltas.length && j < root.topProcCount; j++) {
                top.push({ n: deltas[j].n, c: deltas[j].d / total })
            }
            root.topProcs = top
            // ticks are 10 ms each, so total × 10 / elapsed-ms = busy cores
            var elapsed = now - root.prevProcTime
            root.cpuLoad = (root.prevProcTime > 0 && elapsed > 0) ? total * 10 / elapsed : 0

            root.prevProcTicks = cur
            root.prevProcTime = now
        }
    }

    Canvas {
        id: canvas
        anchors.fill: parent

        onPaint: {
            var ctx = getContext("2d")
            ctx.clearRect(0, 0, width, height)

            var h = root.history
            if (h.length < 2) return

            // Discharge plots positive, charge negative: the Y range spans
            // [min(0, trough), max(10, peak)] with headroom, zero line between.
            var maxVal = 10.0
            var minVal = 0.0
            for (var i = 0; i < h.length; i++) {
                if (h[i] > maxVal) maxVal = h[i]
                if (h[i] < minVal) minVal = h[i]
            }
            maxVal = maxVal * 1.15
            minVal = minVal * 1.15

            var ht = height
            var n = h.length
            var step = width / (root.maxHistory - 1)
            function yOf(v) { return ht * (maxVal - v) / (maxVal - minVal) }
            var zeroY = yOf(0)

            var hc = Kirigami.Theme.highlightColor

            // zero line, only when charging (negative) data is on screen
            if (minVal < 0) {
                var tc = Kirigami.Theme.textColor
                ctx.strokeStyle = Qt.rgba(tc.r, tc.g, tc.b, 0.25)
                ctx.lineWidth = 1
                ctx.beginPath()
                ctx.moveTo(0, zeroY)
                ctx.lineTo(width, zeroY)
                ctx.stroke()
            }

            // filled area between the line and the zero baseline; a single
            // closed path is correct across zero crossings (nonzero winding)
            ctx.beginPath()
            ctx.moveTo(0, zeroY)
            for (var j = 0; j < n; j++) {
                var x = (root.maxHistory - n + j) * step
                ctx.lineTo(x, yOf(h[j]))
            }
            ctx.lineTo((root.maxHistory - 1) * step, zeroY)
            ctx.closePath()
            // fade toward the zero line from both extremes; collapses to the
            // original two-stop gradient when there is no negative data
            var zf = zeroY / ht
            var grad = ctx.createLinearGradient(0, 0, 0, ht)
            grad.addColorStop(0, Qt.rgba(hc.r, hc.g, hc.b, 0.55))
            grad.addColorStop(zf, Qt.rgba(hc.r, hc.g, hc.b, 0.05))
            if (zf < 1) {
                grad.addColorStop(1, Qt.rgba(hc.r, hc.g, hc.b, 0.55))
            }
            ctx.fillStyle = grad
            ctx.fill()

            // line
            ctx.beginPath()
            for (var k = 0; k < n; k++) {
                var lx = (root.maxHistory - n + k) * step
                var ly = yOf(h[k])
                if (k === 0) ctx.moveTo(lx, ly)
                else ctx.lineTo(lx, ly)
            }
            ctx.strokeStyle = hc
            ctx.lineWidth = 1.5
            ctx.stroke()
        }
    }

    // Label overlaid on the graph, anchored bottom-right: the wattage, with
    // the time-to-empty/full estimate on a smaller second line when enabled.
    // The container is clamped to the widget and each line uses
    // fontSizeMode: Text.Fit, so long text shrinks instead of overflowing.
    Item {
        id: labelContainer
        anchors {
            right: parent.right
            bottom: parent.bottom
            rightMargin: 4
            bottomMargin: 2
        }
        readonly property int pad: 4
        readonly property bool twoLines: timeText.visible
        // Natural text sizes come from TextMetrics, not the Text items'
        // implicit sizes: in Fit mode those follow the fitted font, which
        // follows the container, which would be a binding loop.
        TextMetrics { id: wattMetrics; font: labelText.font; text: labelText.text }
        TextMetrics { id: timeMetrics; font: timeText.font; text: timeText.text }
        readonly property real timeH: twoLines ? timeMetrics.height : 0
        width: Math.min(Math.max(wattMetrics.width, twoLines ? timeMetrics.width : 0) + 2 * pad,
                        parent.width - anchors.rightMargin - 4)
        height: Math.min(wattMetrics.height + timeH + pad,
                         parent.height - anchors.bottomMargin - 2)

        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(Kirigami.Theme.backgroundColor.r,
                           Kirigami.Theme.backgroundColor.g,
                           Kirigami.Theme.backgroundColor.b, 0.6)
            radius: 3
        }

        Text {
            id: labelText
            x: labelContainer.pad
            y: labelContainer.pad / 2
            width: parent.width - 2 * labelContainer.pad
            // Split the height between the lines in proportion to their
            // natural sizes so both shrink together on a short panel
            height: (parent.height - labelContainer.pad) * wattMetrics.height / (wattMetrics.height + labelContainer.timeH)
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            fontSizeMode: Text.Fit
            minimumPointSize: 6
            text: {
                var t = root.currentPower.toFixed(1) + " W"
                if (Plasmoid.configuration.showChargingStatus && root.isCharging) {
                    t += " ⚡"
                }
                return t
            }
            font.pointSize: Kirigami.Theme.defaultFont.pointSize
            font.bold: Plasmoid.configuration.makeFontBold
            color: Kirigami.Theme.textColor
        }

        Text {
            id: timeText
            visible: root.showTimeEstimate && root.timeEstimateSec >= 0
            x: labelContainer.pad
            y: labelText.y + labelText.height
            width: parent.width - 2 * labelContainer.pad
            height: parent.height - labelContainer.pad - labelText.height
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            fontSizeMode: Text.Fit
            minimumPointSize: 5
            text: root.isCharging
                  ? i18nc("compact time to full, e.g. 1h25m", "%1 to full", root.fmtDuration(root.timeEstimateSec, true))
                  : i18nc("compact time to empty, e.g. 3h05m", "%1 left", root.fmtDuration(root.timeEstimateSec, true))
            font.pointSize: Kirigami.Theme.defaultFont.pointSize * 0.85
            font.bold: Plasmoid.configuration.makeFontBold
            color: Kirigami.Theme.textColor
            opacity: 0.85
        }
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (windowLoader.active) {
                windowLoader.item.show()
                windowLoader.item.raise()
                windowLoader.item.requestActivate()
            } else {
                windowLoader.active = true
            }
        }
    }

    // The history window is created on first click and then kept alive;
    // closing it only hides it, so its state survives reopen.
    Loader {
        id: windowLoader
        active: false
        source: "HistoryWindow.qml"
        onLoaded: {
            item.widgetRoot = root
            item.show()
            item.raise()
            item.requestActivate()
        }
    }
}
