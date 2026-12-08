import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons
import qs.Ui

// What the Layer Lens drop-down shows. LensBackend.qml owns the state and does
// the work; this only lays it out, so it can also be drawn on its own.
//
// It has three parts, and they are different kinds of thing. The first is
// Bazecor's own Layer Lens settings, the ones in its tray menu, sent to the
// running app as command-line flags. The second is how the desktop treats the
// overlay's window, which Bazecor has no say in on Wayland and which this
// plugin does with Hyprland window rules. The last is Bazecor itself: opening
// it, quitting it, and whether it keeps a tray icon now that this stands in
// for the menu on it.
Flickable {
    id: view

    // A LensBackend: everything read here and every function called is
    // declared there.
    required property var lens
    property QtObject bar: null
    property color foreground: "white"
    property color dim: Qt.darker(foreground, 1.55)
    property string fontFamily: Style.font.family

    implicitHeight: content.implicitHeight
    contentWidth: width
    contentHeight: content.implicitHeight
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    flickableDirection: Flickable.VerticalFlick
    // A slider being dragged must not also scroll the list under it.
    interactive: contentHeight > height && !timeRow.dragging && !opacityRow.dragging
    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

    // Anything asked of Bazecor needs a running Bazecor to ask. Showing and
    // hiding the overlay also needs a build with the flag for it, and the
    // settings need a build with theirs and a settings file to show their
    // state from.
    readonly property bool canControl: lens.bazecorFound && lens.bazecorRunning
    readonly property bool canToggle: canControl && lens.canToggle
    readonly property bool canSet: canControl && lens.canSet

    // Inline components do not see this file's ids, so each is handed the
    // view to take its colours and font from.
    component Label: Text {
        required property var theme

        Layout.fillWidth: true
        textFormat: Text.PlainText
        color: theme.foreground
        font.family: theme.fontFamily
        font.pixelSize: Style.font.body
        elide: Text.ElideRight
    }

    component Hint: Text {
        required property var theme

        Layout.fillWidth: true
        textFormat: Text.PlainText
        color: theme.dim
        font.family: theme.fontFamily
        font.pixelSize: Style.font.bodySmall
        wrapMode: Text.WordWrap
    }

    component SwitchRow: RowLayout {
        id: switchRow

        required property var theme
        property string label: ""
        property string hint: ""
        property bool checked: false
        signal toggled()

        Layout.fillWidth: true
        spacing: Style.space(8)

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0

            Label { theme: switchRow.theme; text: switchRow.label }
            Hint { theme: switchRow.theme; text: switchRow.hint; visible: text.length > 0 }
        }

        ToggleSwitch {
            checked: switchRow.checked
            foreground: switchRow.theme.foreground
            onToggled: switchRow.toggled()
        }
    }

    component SliderRow: ColumnLayout {
        id: sliderRow

        required property var theme
        property string label: ""
        property string unit: ""
        property int value: 0
        property int minimum: 0
        property int maximum: 100
        // Values land on multiples of this, both while dragging and on release.
        property int snap: 1
        readonly property alias dragging: slider.dragging
        signal committed(int value)

        function snapped(raw) {
            var stepped = Math.round(Number(raw) / snap) * snap
            return Math.max(minimum, Math.min(maximum, stepped))
        }

        Layout.fillWidth: true
        spacing: 0
        opacity: enabled ? 1 : 0.45

        RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(8)

            Label { theme: sliderRow.theme; text: sliderRow.label }

            Text {
                textFormat: Text.PlainText
                text: sliderRow.snapped(slider.liveValue) + sliderRow.unit
                color: slider.dragging ? sliderRow.theme.foreground : sliderRow.theme.dim
                font.family: sliderRow.theme.fontFamily
                font.pixelSize: Style.font.bodySmall
            }
        }

        PanelSlider {
            id: slider
            Layout.fillWidth: true
            bar: sliderRow.theme.bar
            minimum: sliderRow.minimum
            maximum: sliderRow.maximum
            step: sliderRow.snap
            integer: true
            value: sliderRow.value
            onReleased: function (raw) { sliderRow.committed(sliderRow.snapped(raw)) }
        }
    }

    ColumnLayout {
        id: content
        width: view.width
        spacing: Style.space(4)

        PanelSectionHeader {
            Layout.fillWidth: true
            text: "Layer Lens"
            fontFamily: view.fontFamily
            foreground: view.foreground
        }

        // Without Bazecor there is nothing to show, hide or set. Say so
        // rather than leaving controls that quietly do nothing.
        ColumnLayout {
            visible: !view.lens.bazecorFound
            Layout.fillWidth: true
            spacing: 0

            Label {

                theme: view
                text: "Can't find " + view.lens.commandForDisplay
                maximumLineCount: 1
                wrapMode: Text.NoWrap
            }
            Hint { theme: view; text: "Layer Lens needs Bazecor on your PATH, or bazecorCommand set to it. The window settings below work regardless." }
        }

        ColumnLayout {
            visible: view.lens.bazecorFound && !view.lens.bazecorRunning
            Layout.fillWidth: true
            spacing: Style.space(4)

            Hint { theme: view; text: "Bazecor is not running, so there is no overlay to show." }

            Button {
                Layout.fillWidth: true
                text: "Start Bazecor"
                iconText: "\u{F040A}"
                fontFamily: view.fontFamily
                foreground: view.foreground
                onClicked: view.lens.startBazecor()
            }
        }

        // Show/hide, the thing most likely to be wanted on opening this.
        Button {
            visible: view.canToggle
            Layout.fillWidth: true
            text: view.lens.overlayVisible ? "Hide the overlay" : "Show the overlay"
            iconText: view.lens.overlayVisible ? "\u{F06D0}" : "\u{F06D1}"
            fontFamily: view.fontFamily
            foreground: view.foreground
            onClicked: view.lens.toggleLens()
        }

        Hint {

            theme: view
            visible: view.canToggle && view.lens.settingsKnown && !view.lens.lensEnabled
            text: "Layer Lens is turned off in Bazecor's Preferences, so the overlay will not come up."
        }

        // A build from before the flags this works through takes one for an
        // ordinary launch and brings up its main window. Say what is missing
        // and where to get it, rather than offer controls that would do that.
        Hint {

            theme: view
            visible: view.canControl && view.lens.canToggle && !view.lens.canSet
            text: "This is an older build of Bazecor. It shows and hides the overlay from here, and takes none of the other settings. For the build that does, run install-bazecor.sh in this plugin's folder, then quit Bazecor and start it again."
        }

        Hint {

            theme: view
            visible: view.canControl && !view.lens.canToggle
            text: "This build of Bazecor takes nothing from here: it has none of the command-line flags this drop-down works through. The plugin's README names the build that does. The window settings below work regardless."
        }

        Hint {

            theme: view
            visible: view.canSet && !view.lens.settingsKnown
            text: "Bazecor's settings file could not be read, so its Layer Lens settings are not shown here."
        }

        ColumnLayout {
            visible: view.canSet && view.lens.settingsKnown
            Layout.fillWidth: true
            spacing: Style.space(4)

            SwitchRow {

                theme: view
                label: "Resize Mode"
                hint: "Lets you move and resize the overlay"
                checked: view.lens.resizeMode
                onToggled: view.lens.setResizeMode(!checked)
            }

            SwitchRow {

                theme: view
                label: "Show on layer change"
                hint: "Brings the overlay up while a layer is held"
                checked: view.lens.autoShow
                onToggled: view.lens.setAutoShow(!checked)
            }

            SliderRow {

                theme: view
                id: timeRow
                // As in Bazecor's own menu: it does nothing while the overlay
                // is not shown on layer changes.
                enabled: view.lens.autoShow
                label: "Display time"
                unit: " s"
                minimum: 1
                maximum: 10
                value: view.lens.displaySeconds
                onCommitted: function (seconds) { view.lens.setDisplaySeconds(seconds) }
            }

            SliderRow {

                theme: view
                id: opacityRow
                label: "Opacity"
                unit: "%"
                minimum: 10
                maximum: 100
                snap: 5
                value: view.lens.opacityPercent
                onCommitted: function (percent) { view.lens.setOpacityPercent(percent) }
            }
        }

        PanelSeparator { Layout.fillWidth: true }

        // Hyprland's side: how the overlay's window is treated. These work
        // whether or not Bazecor is running.
        PanelSectionHeader {
            Layout.fillWidth: true
            text: "Overlay window"
            fontFamily: view.fontFamily
            foreground: view.foreground
        }

        Repeater {
            model: [
                {
                    key: "floatOverlay",
                    label: "Keep it floating",
                    hint: "Stops the overlay being tiled into your layout"
                },
                {
                    key: "pinOverlay",
                    label: "Follow me across workspaces",
                    hint: "An overlay you can only see on one workspace is not much of an overlay"
                },
                {
                    key: "themedBorder",
                    label: "Border in your theme colour",
                    hint: "Themed while focused, invisible when not"
                },
                {
                    key: "rememberPosition",
                    label: "Reopen where you left it",
                    hint: "Wayland lets no app place its own window, so the compositor is told"
                },
                {
                    key: "noInitialFocus",
                    label: "Leave keyboard focus alone",
                    hint: "Otherwise the overlay takes your typing each time it appears"
                },
                {
                    key: "noTitlebar",
                    label: "No title bar",
                    hint: "Leaves off the bar Omarchy puts on floating windows"
                },
                {
                    key: "noBlur",
                    label: "No blur behind it",
                    hint: "Keeps what is under the overlay sharp"
                }
            ]

            delegate: SwitchRow {

                theme: view
                required property var modelData

                label: modelData.label
                hint: modelData.hint
                checked: view.lens.setting(modelData.key, true) === true
                onToggled: view.lens.setFlag(modelData.key, !checked)
            }
        }

        PanelSeparator {
            visible: view.lens.bazecorFound
            Layout.fillWidth: true
        }

        PanelSectionHeader {
            visible: view.lens.bazecorFound
            Layout.fillWidth: true
            text: "Bazecor"
            fontFamily: view.fontFamily
            foreground: view.foreground
        }

        // Everything on Bazecor's tray menu is in this drop-down, so its icon
        // can go. Bazecor takes it away itself and keeps running. There is no
        // icon to turn on or off unless it is set to stay in the background.
        SwitchRow {

            theme: view
            visible: view.canSet && view.lens.settingsKnown
            enabled: view.lens.runInBackground
            opacity: enabled ? 1 : 0.45
            label: "Tray icon"
            hint: view.lens.runInBackground
                ? "Bazecor's own icon and menu in the tray"
                : "Bazecor has one only while it is set to keep running in the background"
            checked: view.lens.runInBackground && view.lens.trayIcon
            onToggled: view.lens.setTrayIcon(!checked)
        }

        // The rest of Bazecor's tray menu.
        RowLayout {
            visible: view.lens.bazecorFound
            Layout.fillWidth: true
            spacing: Style.space(8)

            Button {
                Layout.fillWidth: true
                text: "Open Bazecor"
                iconText: "\u{F03CC}"
                fontFamily: view.fontFamily
                foreground: view.foreground
                onClicked: view.lens.openBazecor()
            }

            // A build without the flag for it is quit from its own tray menu.
            Button {
                visible: view.lens.bazecorRunning && view.lens.canSet
                Layout.fillWidth: true
                text: "Quit Bazecor"
                iconText: "\u{F0425}"
                fontFamily: view.fontFamily
                foreground: view.foreground
                onClicked: view.lens.quitBazecor()
            }
        }
    }
}
