import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import "layout.js" as Layout

Scope {
    id: switcher
    required property color accent
    required property var output
    signal opening()
    property var cards: []
    property var history: []
    property int index: -1
    property var originScreen: null
    property bool opened: false
    property bool leftAlt: false
    property bool rightAlt: false
    property int captured: 0

    function addressOf(w) { return String(w?.address ?? "").toLowerCase().replace(/^0x/,""); }
    function remember() {
        const a = addressOf(Hyprland.activeToplevel);
        if (a) history = [a, ...history.filter(x => x !== a)].slice(0,128);
    }
    function current() {
        const map = new Map();
        for (const w of Hyprland.toplevels.values) {
            const a = addressOf(w);
            if (a && w?.lastIpcObject?.mapped !== false && !w?.lastIpcObject?.hidden)
                map.set(a,w);
        }
        return map;
    }
    function historyRank(w) {
        const n = Number(w?.lastIpcObject?.focusHistoryID);
        return Number.isInteger(n) && n >= 0 ? n : 999999;
    }
    function snapshot() {
        const map = current(), active = addressOf(Hyprland.activeToplevel);
        const ids = [...new Set([active, ...history, ...Array.from(map.keys()).sort((a,b) => historyRank(map.get(a))-historyRank(map.get(b)))])];
        return ids.filter(a => map.has(a)).map(a => {
            const w = map.get(a);
            const className = String(w.wayland?.appId || w.lastIpcObject?.class || "");
            const id = className.replace(/\.desktop$/i,"");
            const key = id.toLowerCase();
            const app = (id ? DesktopEntries.byId(id) : null) || (key ? DesktopEntries.applications.values.find(d =>
                String(d.id || "").replace(/\.desktop$/i,"").toLowerCase() === key || String(d.startupClass || "").toLowerCase() === key) : null);
            const desk = String(w.workspace?.name || w.lastIpcObject?.workspace?.name || "").replace(/^special:/,"");
            return { address:a, window:w, title:String(w.title || app?.name || className || "Окно"),
                     name:String(app?.name || className || "Приложение"),
                     icon:(app?.icon || id ? Quickshell.iconPath(app?.icon || id,true) : "") || Qt.resolvedUrl("icons/application-fallback.svg"), workspace:desk };
        });
    }
    function step(delta) {
        if (!opened) {
            const records = snapshot();
            if (records.length < 2) return;
            originScreen = output;
            if (!originScreen) return;
            cards = records;
            captured = 0;
            index = delta < 0 ? cards.length - 1 : 1;
            opening();
            opened = true;
        } else {
            const keep = cards[index]?.address || "";
            const active = current();
            const refreshed = cards.filter(c => active.has(c.address));
            if (!refreshed.length) { finish(false); return; }
            if (refreshed.length !== cards.length) cards = refreshed;
            const prev = cards.findIndex(c => c.address === keep);
            index = prev < 0 ? Math.min(index,cards.length-1) : (prev + delta + cards.length) % cards.length;
        }
        watchdog.restart();
    }
    function finish(activate) {
        if (!opened) return;
        const chosen = cards[index]?.address || "";
        const w = activate ? current().get(chosen) : null;
        opened = false;
        watchdog.stop();
        cards = [];
        index = -1;
        captured = 0;
        if (w?.wayland) Qt.callLater(() => { const t = current().get(chosen); if (t?.wayland) t.wayland.activate(); });
    }
    Timer { id: watchdog; interval: 12000; onTriggered: switcher.finish(false) }
    Connections { target: Hyprland; function onActiveToplevelChanged() { switcher.remember(); } }
    Component.onCompleted: remember()
    GlobalShortcut { appid: "vesper"; name: "switch_next"; onPressed: switcher.step(1) }
    GlobalShortcut { appid: "vesper"; name: "switch_previous"; onPressed: switcher.step(-1) }
    GlobalShortcut {
        appid: "vesper"; name: "switch_alt_left"
        onPressed: switcher.leftAlt = true
        onReleased: { switcher.leftAlt = false; if (!switcher.rightAlt) switcher.finish(true); }
    }
    GlobalShortcut {
        appid: "vesper"; name: "switch_alt_right"
        onPressed: switcher.rightAlt = true
        onReleased: { switcher.rightAlt = false; if (!switcher.leftAlt) switcher.finish(true); }
    }
    IpcHandler {
        target: "windowSwitcher"
        function step(delta: int): void { switcher.step(delta < 0 ? -1 : 1); }
        function accept(): void { switcher.finish(true); }
        function cancel(): void { switcher.finish(false); }
        function status(): string {
            return JSON.stringify({opened:switcher.opened,index:switcher.index,count:switcher.cards.length,
                active:switcher.cards[switcher.index]?.address || "",previews:switcher.captured});
        }
    }

    LazyLoader {
        active: switcher.opened
        PanelWindow {
            id: panel
            screen: switcher.originScreen
            visible: switcher.opened
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.namespace: "vesper-switcher"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
            readonly property int cap: Math.max(1,Math.min(Layout.choose(screen,4,5,6),Math.floor((Layout.width(screen)-48)/180)))
            readonly property int cardWidth: Math.max(84,Math.min(Layout.choose(screen,180,210,262),Math.floor((Layout.width(screen)-56)/cap)-8))
            readonly property int previewHeight: Layout.choose(screen,100,116,145)
            readonly property int cardHeight: previewHeight + 51
            readonly property int titleSize: Layout.wide(screen) ? 15 : 13
            readonly property int detailSize: Layout.wide(screen) ? 13 : 11
            readonly property int page: Math.max(0,Math.floor(switcher.index/cap))
            readonly property var pageCards: switcher.cards.slice(page * cap,(page+1)*cap)
            implicitWidth: Layout.fit(Math.max(cardWidth+28,pageCards.length * (cardWidth + 8) + 32),Layout.width(screen),12,12)
            implicitHeight: cardHeight + 51

            Item {
                anchors.fill: parent
                focus: true
                Component.onCompleted: forceActiveFocus()
                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Escape) switcher.finish(false);
                    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) switcher.finish(true);
                    else if (event.key === Qt.Key_Left) switcher.step(-1);
                    else if (event.key === Qt.Key_Right) switcher.step(1);
                    else return;
                    event.accepted = true;
                }
                Keys.onReleased: event => {
                    if ((event.key === Qt.Key_Alt || event.key === Qt.Key_AltGr) && !switcher.leftAlt && !switcher.rightAlt)
                        switcher.finish(true);
                }
                Rectangle {
                    anchors.fill: parent; anchors.margins: 2
                    radius: 19; border.color: "#5cffffff"; color: "#e6191a20"
                    gradient: Gradient {
                        GradientStop { position: 0; color: "#ed262731" }
                        GradientStop { position: 1; color: "#ed15161d" }
                    }
                }
                Text {
                    anchors { left: parent.left; top: parent.top; leftMargin: 17; topMargin: 12 }
                    text: "Окна"; color: "#f5f2fa"; font.family: "IBM Plex Sans"; font.pixelSize: 14; font.weight: Font.DemiBold
                }
                Text {
                    anchors { right: parent.right; top: parent.top; rightMargin: 17; topMargin: 14 }
                    text: (switcher.index + 1) + " / " + switcher.cards.length
                    color: "#bac0cc"; font.family: "IBM Plex Sans"; font.pixelSize: 12
                }
                Row {
                    anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 37 }
                    spacing: 8
                    onChildrenChanged: if (switcher.opened) switcher.captured = 0
                    Repeater {
                        model: panel.pageCards
                        delegate: Rectangle {
                            id: card
                            required property int index
                            required property var modelData
                            readonly property int position: panel.page * panel.cap + index
                            readonly property bool chosen: switcher.index === position
                            width: panel.cardWidth; height: panel.cardHeight; radius: 12
                            color: chosen ? Qt.tint("#32343d",Qt.rgba(switcher.accent.r,switcher.accent.g,switcher.accent.b,0.22)) : "#272933"
                            border.color: chosen ? switcher.accent : "#32ffffff"
                            border.width: chosen ? 2 : 1
                            Item {
                                id: frame
                                anchors { top: parent.top; left: parent.left; right: parent.right; margins: 7 }
                                height: panel.previewHeight
                                clip: true
                                Rectangle { anchors.fill: parent; radius: 6; color: "#15161b" }
                                IconImage {
                                    anchors.centerIn: parent; width: 36; height: 36
                                    source: card.modelData.icon; visible: !copy.hasContent
                                }
                                ScreencopyView {
                                    id: copy
                                    anchors.centerIn: parent
                                    captureSource: card.modelData.window?.wayland ?? null
                                    live: false
                                    constraintSize: Qt.size(frame.width,frame.height)
                                    onHasContentChanged: if (hasContent) switcher.captured += 1
                                }
                            }
                            IconImage {
                                id: appIcon
                                x: 9; y: frame.y + frame.height + 13; width: 21; height: 21
                                source: card.modelData.icon
                            }
                            Text {
                                anchors { left: appIcon.right; leftMargin: 6; right: parent.right; rightMargin: 8 }
                                y: frame.y + frame.height + 6; text: card.modelData.title; textFormat: Text.PlainText
                                elide: Text.ElideRight; color: "#f4f3fa"
                                font.family: "IBM Plex Sans"; font.pixelSize: panel.titleSize; font.weight: Font.DemiBold
                            }
                            Text {
                                anchors { left: appIcon.right; leftMargin: 6; right: parent.right; rightMargin: 8 }
                                y: frame.y + frame.height + 8 + panel.titleSize; text: card.modelData.name + (card.modelData.workspace ? " · Стол " + card.modelData.workspace : "")
                                textFormat: Text.PlainText; elide: Text.ElideRight; color: "#aeb3c1"
                                font.family: "IBM Plex Sans"; font.pixelSize: panel.detailSize
                            }
                            MouseArea { anchors.fill: parent; onClicked: { switcher.index = card.position; switcher.finish(true); } }
                        }
                    }
                }
            }
        }
    }
}
