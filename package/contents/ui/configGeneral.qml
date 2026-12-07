import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    property alias cfg_showSlider: showSlider.checked
    property alias cfg_showPercent: showPercent.checked
    property alias cfg_sliderWidth: sliderWidth.value
    property alias cfg_stepSize: stepSize.value
    property alias cfg_panelControlsAll: panelControlsAll.checked
    property alias cfg_presets: presets.text
    property alias cfg_middleClickValue: middleClickValue.value
    property alias cfg_refreshInterval: refreshInterval.value

    Kirigami.FormLayout {
        QQC2.CheckBox { id: showSlider; Kirigami.FormData.label: i18n("Panel:"); text: i18n("Show slider") }
        QQC2.CheckBox { id: showPercent; text: i18n("Show percentage") }
        QQC2.SpinBox {
            id: sliderWidth; Kirigami.FormData.label: i18n("Slider width:")
            from: 3; to: 30; enabled: showSlider.checked
            textFromValue: (v) => i18np("%1 unit", "%1 units", v)
        }
        QQC2.CheckBox {
            id: panelControlsAll
            Kirigami.FormData.label: i18n("Multiple monitors:")
            text: i18n("Panel slider controls all monitors")
        }
        Item { Kirigami.FormData.isSection: true }
        QQC2.SpinBox {
            id: stepSize; Kirigami.FormData.label: i18n("Scroll step:")
            from: 1; to: 50
            textFromValue: (v) => v + "%"
        }
        QQC2.SpinBox {
            id: middleClickValue; Kirigami.FormData.label: i18n("Middle-click sets:")
            from: 0; to: 100
            textFromValue: (v) => v + "%"
        }
        QQC2.TextField {
            id: presets; Kirigami.FormData.label: i18n("Presets:")
            placeholderText: "0,25,50,75,100"
        }
        QQC2.SpinBox {
            id: refreshInterval; Kirigami.FormData.label: i18n("Re-read monitors every (ddcutil mode):")
            from: 0; to: 3600; stepSize: 10
            textFromValue: (v) => v === 0 ? i18n("never") : i18np("%1 second", "%1 seconds", v)
        }
    }
}
