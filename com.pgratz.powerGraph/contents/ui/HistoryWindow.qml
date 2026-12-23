import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami

Window {
    id: win

    // Set by the Loader in main.qml; all bindings below guard against null.
    property var widgetRoot: null

    readonly property var hist: widgetRoot ? widgetRoot.fullHistory : []
    readonly property real pxPerSample: 4
    // Height reserved under the plot for the time-axis labels
    readonly property int xLabelSpace: 20

    // Sample under the pointer (-1 when not hovering) and the pointer's y in
    // viewport coordinates, used to place the tooltip
    property int hoverIndex: -1
    property real hoverY: 0

    readonly property real peakW: {
        var h = hist
        if (h.length === 0) return 0
        var m = h[0].w
        for (var i = 1; i < h.length; i++) {
            if (h[i].w > m) m = h[i].w
        }
        return m
    }
    // Same auto-scale rule as the panel graph: discharge positive, charge
    // negative — peak + 15% headroom with a 10 W floor above zero, and the
    // deepest charging sample + 15% headroom below (0 when never charging).
    readonly property real maxVal: Math.max(10, peakW) * 1.15
    readonly property real minVal: Math.min(0, minW) * 1.15
    readonly property real gridStep: niceStep((maxVal - minVal) / 4)

    readonly property real avgW: {
        var h = hist
        if (h.length === 0) return 0
        var s = 0
        for (var i = 0; i < h.length; i++) s += h[i].w
        return s / h.length
    }
    readonly property real minW: {
        var h = hist
        if (h.length === 0) return 0
        var m = h[0].w
        for (var i = 1; i < h.length; i++) {
            if (h[i].w < m) m = h[i].w
        }
        return m
    }

    function niceStep(raw) {
        var mag = Math.pow(10, Math.floor(Math.log(raw) / Math.LN10))
        var norm = raw / mag
        var n = norm <= 1 ? 1 : norm <= 2 ? 2 : norm <= 5 ? 5 : 10
        return n * mag
    }

    // Shared watts→y transform for both canvases (their plot heights match,
    // but each passes its own so it stays self-contained)
    function yFor(v, plotH) {
        return plotH * (maxVal - v) / (maxVal - minVal)
    }

    function fmtWatts(v) {
        return i18n("%1 W", v.toFixed(1))
    }

    // Recompute the hovered sample from the pointer position. Also called
    // when the content scrolls under a stationary pointer (new samples while
    // following, or the user dragging), so the crosshair never drifts.
    function updateHover() {
        var h = hist
        if (!hover.hovered || h.length === 0) {
            hoverIndex = -1
        } else {
            var idx = Math.round((hover.point.position.x + flick.contentX) / pxPerSample)
            hoverIndex = Math.max(0, Math.min(h.length - 1, idx))
            hoverY = hover.point.position.y
        }
        dataCanvas.requestPaint()
    }

    function esc(str) {
        return String(str).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    }

    // Rich-text body of the hover tooltip: time + watts, then the top CPU
    // consumers of that sample interval, then the previous sample's top
    // process when it differs — battery readings are firmware-smoothed and
    // lag a CPU burst by a sample or so, so the culprit often sits one
    // sample to the left of the spike.
    function tooltipHtml(idx) {
        var h = hist
        if (idx < 0 || idx >= h.length) return ""
        var e = h[idx]
        var html = "<b>" + Qt.formatTime(new Date(e.t), "hh:mm:ss")
                 + "&nbsp;&nbsp;" + esc(fmtWatts(e.w)) + "</b>"
        var procs = e.p || []
        if (procs.length > 0) {
            html += "<table cellspacing='0' cellpadding='0'>"
            html += "<tr><td colspan='2'>" + esc(i18n("CPU load: %1 cores", (e.u || 0).toFixed(1))) + "</td></tr>"
            for (var i = 0; i < procs.length; i++) {
                html += "<tr><td>" + esc(procs[i].n) + "&nbsp;&nbsp;&nbsp;</td>"
                      + "<td align='right'>" + Math.round(procs[i].c * 100) + "&nbsp;%</td></tr>"
            }
            html += "</table>"
        }
        if (idx > 0) {
            var pp = h[idx - 1].p || []
            if (pp.length > 0 && (procs.length === 0 || pp[0].n !== procs[0].n)) {
                html += "<i>" + esc(i18n("before: %1", pp[0].n + " " + Math.round(pp[0].c * 100) + " %")) + "</i>"
            }
        }
        return html
    }

    title: i18n("Power Consumption History")
    width: 800
    height: 400
    minimumWidth: 400
    minimumHeight: 250
    color: Kirigami.Theme.backgroundColor
    // Independent top-level window, not a transient of the panel (which would
    // make some window managers place it centered on the panel strip)
    transientParent: null

    onWidgetRootChanged: {
        if (widgetRoot) {
            width = widgetRoot.savedWindowWidth
            height = widgetRoot.savedWindowHeight
        }
    }

    onHistChanged: {
        if (flick.follow) {
            flick.contentX = Math.max(0, flick.contentWidth - flick.width)
        }
        updateHover()   // repaints dataCanvas
        yAxisCanvas.requestPaint()
    }

    // Default close is not prevented: the window just hides, and the Loader in
    // main.qml keeps the object alive for the next click.
    onClosing: (close) => {
        if (widgetRoot) {
            widgetRoot.saveWindowSize(width, height)
        }
    }

    Shortcut {
        sequences: [StandardKey.Cancel]
        onActivated: win.close()
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Kirigami.Units.largeSpacing
        spacing: Kirigami.Units.smallSpacing

        RowLayout {
            visible: win.widgetRoot ? win.widgetRoot.showStatsBar : true
            spacing: Kirigami.Units.gridUnit

            QQC2.Label {
                font.bold: true
                text: i18n("Current: %1", win.fmtWatts(win.widgetRoot ? win.widgetRoot.currentPower : 0))
                      + (win.widgetRoot && win.widgetRoot.isCharging ? " ⚡" : "")
            }
            QQC2.Label { text: i18n("Average: %1", win.fmtWatts(win.avgW)) }
            QQC2.Label { text: i18n("Min: %1", win.fmtWatts(win.minW)) }
            QQC2.Label { text: i18n("Max: %1", win.fmtWatts(win.peakW)) }
            QQC2.Label {
                visible: win.widgetRoot ? win.widgetRoot.timeEstimateSec >= 0 : false
                text: win.widgetRoot ? win.widgetRoot.timeEstimateLabel : ""
            }
            QQC2.Label {
                visible: win.widgetRoot ? win.widgetRoot.timeEstimateSec >= 0 : false
                opacity: 0.6
                text: win.widgetRoot
                      ? i18n("(%1 avg over %2 min)",
                             win.fmtWatts(Math.abs(win.widgetRoot.estimateAvgW)),
                             win.widgetRoot.estimateWindowMinutes)
                      : ""
            }
            Item { Layout.fillWidth: true }
            QQC2.Label {
                opacity: 0.6
                text: i18n("%1 samples", win.hist.length)
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            // Fixed watt-axis gutter; label positions match the gridlines
            // drawn by dataCanvas
            Canvas {
                id: yAxisCanvas
                Layout.preferredWidth: 46
                Layout.fillHeight: true

                onPaint: {
                    var ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)
                    var plotH = height - win.xLabelSpace
                    var tc = Kirigami.Theme.textColor
                    ctx.fillStyle = Qt.rgba(tc.r, tc.g, tc.b, 0.8)
                    ctx.font = "10px " + Kirigami.Theme.defaultFont.family
                    ctx.textAlign = "right"
                    ctx.textBaseline = "middle"
                    // Integer multiples of gridStep so 0 lands exactly on 0
                    // (accumulating v += gridStep drifts and can label "-0.0")
                    for (var k = Math.ceil(win.minVal / win.gridStep); k * win.gridStep < win.maxVal; k++) {
                        var v = k * win.gridStep
                        var y = win.yFor(v, plotH)
                        var label = (win.gridStep >= 1 ? v.toFixed(0) : v.toFixed(1)) + " W"
                        ctx.fillText(label, width - 6, Math.max(y, 6))
                    }
                }
            }

            // The plot viewport. The Canvas stays viewport-sized and redraws
            // the visible slice on scroll — a Canvas as wide as the whole
            // history could exceed the GPU texture size limit. The Flickable
            // on top is empty and only provides scrolling + the scrollbar.
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true

                Canvas {
                    id: dataCanvas
                    anchors.fill: parent

                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()

                    onPaint: {
                        var ctx = getContext("2d")
                        ctx.clearRect(0, 0, width, height)

                        var plotH = height - win.xLabelSpace
                        var tc = Kirigami.Theme.textColor
                        var hc = Kirigami.Theme.highlightColor

                        // horizontal gridlines (position-independent, so they
                        // can be drawn in viewport coordinates); the zero line
                        // is emphasized when charging data pulls the axis down
                        ctx.lineWidth = 1
                        for (var g = Math.ceil(win.minVal / win.gridStep); g * win.gridStep < win.maxVal; g++) {
                            var gy = win.yFor(g * win.gridStep, plotH)
                            ctx.strokeStyle = Qt.rgba(tc.r, tc.g, tc.b,
                                (g === 0 && win.minVal < 0) ? 0.35 : 0.15)
                            ctx.beginPath()
                            ctx.moveTo(0, gy)
                            ctx.lineTo(width, gy)
                            ctx.stroke()
                        }

                        var h = win.hist
                        if (h.length < 2) return

                        var px = win.pxPerSample
                        var offset = flick.contentX
                        var first = Math.max(0, Math.floor(offset / px) - 1)
                        var last = Math.min(h.length - 1, Math.ceil((offset + width) / px) + 1)

                        // filled area between the line and the zero baseline;
                        // a single closed path is correct across zero
                        // crossings (nonzero winding)
                        var zeroY = win.yFor(0, plotH)
                        ctx.beginPath()
                        ctx.moveTo(first * px - offset, zeroY)
                        for (var i = first; i <= last; i++) {
                            ctx.lineTo(i * px - offset, win.yFor(h[i].w, plotH))
                        }
                        ctx.lineTo(last * px - offset, zeroY)
                        ctx.closePath()
                        // fade toward the zero line from both extremes;
                        // collapses to the original two-stop gradient when
                        // there is no charging data
                        var zf = zeroY / plotH
                        var grad = ctx.createLinearGradient(0, 0, 0, plotH)
                        grad.addColorStop(0, Qt.rgba(hc.r, hc.g, hc.b, 0.55))
                        grad.addColorStop(zf, Qt.rgba(hc.r, hc.g, hc.b, 0.05))
                        if (zf < 1) {
                            grad.addColorStop(1, Qt.rgba(hc.r, hc.g, hc.b, 0.55))
                        }
                        ctx.fillStyle = grad
                        ctx.fill()

                        // line
                        ctx.beginPath()
                        for (var k = first; k <= last; k++) {
                            var lx = k * px - offset
                            var ly = win.yFor(h[k].w, plotH)
                            if (k === first) ctx.moveTo(lx, ly)
                            else ctx.lineTo(lx, ly)
                        }
                        ctx.strokeStyle = hc
                        ctx.lineWidth = 1.5
                        ctx.stroke()

                        // hover crosshair and marker on the hovered sample
                        var hi = win.hoverIndex
                        if (hi >= first && hi <= last) {
                            var hx = hi * px - offset
                            ctx.strokeStyle = Qt.rgba(tc.r, tc.g, tc.b, 0.4)
                            ctx.lineWidth = 1
                            ctx.beginPath()
                            ctx.moveTo(hx, 0)
                            ctx.lineTo(hx, plotH)
                            ctx.stroke()
                            ctx.fillStyle = hc
                            ctx.beginPath()
                            ctx.arc(hx, win.yFor(h[hi].w, plotH), 3, 0, 2 * Math.PI)
                            ctx.fill()
                        }

                        // time labels from the sample timestamps
                        var stride = Math.max(1, Math.round(120 / px))
                        var spanMs = h[h.length - 1].t - h[0].t
                        var fmt = spanMs < 10 * 60 * 1000 ? "hh:mm:ss" : "hh:mm"
                        ctx.fillStyle = Qt.rgba(tc.r, tc.g, tc.b, 0.7)
                        ctx.font = "10px " + Kirigami.Theme.defaultFont.family
                        ctx.textAlign = "center"
                        ctx.textBaseline = "alphabetic"
                        for (var m = Math.ceil(first / stride) * stride; m <= last; m += stride) {
                            ctx.fillText(Qt.formatTime(new Date(h[m].t), fmt),
                                         m * px - offset, height - 5)
                        }
                    }
                }

                Flickable {
                    id: flick
                    anchors.fill: parent
                    contentWidth: Math.max(win.hist.length * win.pxPerSample, width)
                    contentHeight: height
                    boundsBehavior: Flickable.StopAtBounds

                    // Stay pinned to the newest data unless the user has
                    // scrolled back in time; scrolling to the right edge
                    // re-enables following.
                    property bool follow: true
                    onContentXChanged: {
                        follow = contentX >= contentWidth - width - 2
                        win.updateHover()   // repaints dataCanvas
                    }

                    QQC2.ScrollBar.horizontal: hScrollBar
                }

                // A handler rather than a hover-enabled MouseArea so it
                // composes with the Flickable's drag instead of stealing it
                HoverHandler {
                    id: hover
                    onPointChanged: win.updateHover()
                    onHoveredChanged: win.updateHover()
                }

                // Tooltip for the hovered sample; sits to the right of the
                // crosshair and flips left near the viewport edge
                Rectangle {
                    id: hoverTip
                    visible: win.hoverIndex >= 0 && win.hoverIndex < win.hist.length
                    readonly property real anchorX: win.hoverIndex * win.pxPerSample - flick.contentX
                    readonly property int pad: Kirigami.Units.smallSpacing * 2
                    x: anchorX + 12 + width > parent.width
                       ? Math.max(0, anchorX - 12 - width)
                       : anchorX + 12
                    y: Math.max(0, Math.min(parent.height - height, win.hoverY - height / 2))
                    width: tipLabel.implicitWidth + 2 * pad
                    height: tipLabel.implicitHeight + 2 * pad
                    radius: 3
                    color: Kirigami.Theme.backgroundColor
                    border.width: 1
                    border.color: Qt.rgba(Kirigami.Theme.textColor.r,
                                          Kirigami.Theme.textColor.g,
                                          Kirigami.Theme.textColor.b, 0.3)

                    QQC2.Label {
                        id: tipLabel
                        x: hoverTip.pad
                        y: hoverTip.pad
                        textFormat: Text.RichText
                        text: win.tooltipHtml(win.hoverIndex)
                    }
                }
            }
        }

        // Parented to the layout instead of the flickable so it gets its own
        // row below the time-axis labels rather than overlaying them; the
        // attached property above keeps it synced with the flickable.
        QQC2.ScrollBar {
            id: hScrollBar
            Layout.fillWidth: true
            Layout.leftMargin: yAxisCanvas.width
            orientation: Qt.Horizontal
            policy: flick.contentWidth > flick.width
                    ? QQC2.ScrollBar.AlwaysOn : QQC2.ScrollBar.AsNeeded
        }
    }
}
