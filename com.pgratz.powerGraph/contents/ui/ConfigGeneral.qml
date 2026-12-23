import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

Item {
    property real cfg_updateInterval: 2.0
    property int cfg_historyLength: 60
    property alias cfg_makeFontBold: makeFontBold.checked
    property alias cfg_showChargingStatus: showChargingStatus.checked
    property alias cfg_showStatsTable: showStatsTable.checked
    property alias cfg_annotateProcesses: annotateProcesses.checked
    property alias cfg_logToDisk: logToDisk.checked
    property alias cfg_showTimeEstimate: showTimeEstimate.checked
    property int cfg_estimateWindowMinutes: 5
    // No UI; persisted by the history window itself
    property int cfg_windowWidth: 800
    property int cfg_windowHeight: 400

    ColumnLayout {
        RowLayout {
            QQC2.Label {
                text: i18n("Update interval:")
            }
            // QQC2 SpinBox only handles integers; work in tenths of a second
            QQC2.SpinBox {
                id: updateInterval
                from: 5
                to: 600
                stepSize: 5
                value: Math.round(cfg_updateInterval * 10)
                textFromValue: function(val, locale) { return (val / 10).toFixed(1) + " s" }
                valueFromText: function(text, locale) { return Math.round(parseFloat(text) * 10) }
                onValueModified: cfg_updateInterval = value / 10
            }
        }

        RowLayout {
            QQC2.Label {
                text: i18n("History length:")
            }
            QQC2.SpinBox {
                id: historyLength
                from: 10
                to: 300
                value: cfg_historyLength
                textFromValue: function(val, locale) { return val + " pts" }
                valueFromText: function(text, locale) { return parseInt(text) }
                onValueModified: cfg_historyLength = value
            }
        }

        QQC2.CheckBox {
            id: makeFontBold
            text: i18n("Bold text")
        }

        QQC2.CheckBox {
            id: showChargingStatus
            text: i18n("Show charging indicator")
        }

        QQC2.CheckBox {
            id: showStatsTable
            text: i18n("Show stats bar in history window")
        }

        QQC2.CheckBox {
            id: annotateProcesses
            text: i18n("Record top CPU processes with each sample (shown on hover)")
        }

        QQC2.CheckBox {
            id: logToDisk
            text: i18n("Log samples to ~/.local/share/powerGraph/ (one CSV per day)")
        }

        QQC2.CheckBox {
            id: showTimeEstimate
            text: i18n("Show time to empty / full under the wattage")
        }

        RowLayout {
            QQC2.Label {
                text: i18n("Average power over the last:")
            }
            QQC2.SpinBox {
                id: estimateWindow
                from: 1
                to: 60
                value: cfg_estimateWindowMinutes
                textFromValue: function(val, locale) { return i18np("%1 min", "%1 min", val) }
                valueFromText: function(text, locale) { return parseInt(text) }
                onValueModified: cfg_estimateWindowMinutes = value
            }
            QQC2.Label {
                opacity: 0.7
                text: i18n("for the time estimate")
            }
        }
    }
}
