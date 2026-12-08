import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Bar icon plus its drop-down for Bazecor's Layer Lens.
//
// Layer Lens draws your current keyboard layer on screen. On Wayland an
// application cannot float, pin, or place its own window, so everything that
// makes that overlay behave like an overlay comes from the compositor — which
// is what this plugin supplies, and what the lower half of the drop-down
// controls. The upper half is Bazecor's own tray menu, so that everything to do
// with the overlay is in one place and the tray icon can be hidden.
//
// LensBackend.qml holds the state and does the work, and LensControls.qml lays
// the drop-down out. This file is the bar icon: it ties the two to the bar and
// asks the compositor whether the overlay is on screen.
Panel {
    id: root
    moduleName: "io.github.jondkinney.bazecor-lens"
    ipcTarget: "io.github.jondkinney.bazecor-lens"

    readonly property string overlayTitle: "Dygma Lens"

    LensBackend {
        id: backend
        settings: root.settings
        watching: root.opened
        onOverlayMayChange: settleToggle.restart()
        onCloseRequested: root.close()
    }

    readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
    readonly property color dim: Qt.darker(foreground, 1.55)
    readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

    // The bar sizes each widget slot from its item's implicit size, and Panel
    // is a bare Item whose implicit size stays 0 -- without this the icon
    // renders into a zero-width slot at shell start and never appears.
    implicitWidth: button.implicitWidth
    implicitHeight: button.implicitHeight

    function refreshVisible() {
        Hyprland.refreshToplevels()
        var model = Hyprland.toplevels
        var list = model && model.values ? model.values : []
        for (var i = 0; i < list.length; i++)
            if (list[i] && list[i].title === root.overlayTitle) {
                backend.overlayVisible = true
                return
            }
        backend.overlayVisible = false
    }

    Component.onCompleted: refreshVisible()

    onOpenedChanged: if (opened) refreshVisible()

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event && (event.name === "openwindow" || event.name === "closewindow"))
                root.refreshVisible()
        }
    }

    // The window takes a moment to map or unmap after a toggle lands.
    Timer {
        id: settleToggle
        interval: 900
        onTriggered: root.refreshVisible()
    }

    BarIconButton {
        id: button
        anchors.fill: parent
        bar: root.bar
        // Use the button's own text slot rather than a custom iconComponent: it
        // renders the glyph in the bar's icon font, which a hand-rolled Text has
        // no way to know about — it just draws tofu.
        text: "󰌌"
        // Dimmed while the overlay is off screen, the same way the rest of the
        // bar shows an inactive module.
        foreground: backend.overlayVisible ? root.barForeground : Qt.darker(root.barForeground, 1.55)
        tooltipText: (backend.overlayVisible ? "Layer Lens is showing" : "Layer Lens is hidden")
            + "\nLeft click for settings · right click to toggle"
        onPressed: function (buttonCode) {
            if (buttonCode === Qt.RightButton)
                backend.toggleLens()
            else
                root.toggle()
        }
    }

    KeyboardPanel {
        id: panel
        anchorItem: button
        owner: root
        bar: root.bar
        open: root.opened
        contentWidth: panel.fittedContentWidth(Style.space(360))
        // As tall as its contents, up to what the screen has room for. Past
        // that the list scrolls.
        contentHeight: panel.fittedContentHeight(controls.implicitHeight)

        LensControls {
            id: controls
            anchors.fill: parent
            lens: backend
            bar: root.bar
            foreground: root.foreground
            dim: root.dim
            fontFamily: root.fontFamily
        }
    }
}
