pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import "marks.js" as Marks
import QtQuick.Layouts
import QtQuick.Controls as QQC
import Quickshell.Bluetooth
import Quickshell.Io

Item {
    id: bt
    property color accent: "#9db4ff"
    property color muted: "#aeb7c9"
    property color textColor: "#f4f7fb"
    property string fontFamily: "IBM Plex Sans"
    property bool active: false
    property bool airplane: false
    signal back()
    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property bool canUse: !!adapter && adapter.enabled && !airplane
    readonly property bool busy: bridge.running || operation.length > 0
    readonly property var devices: adapter ? adapter.devices.values
        .filter(d => d && !d.blocked && (d.name || d.deviceName || d.address || d.paired || d.connected))
        .sort((a,b) => stateRank(a) - stateRank(b) || deviceLabel(a).localeCompare(deviceLabel(b)))
        : []

    property var scanningAdapter: null
    property bool scanWaiting: false
    property string operation: ""
    property string deviceTarget: ""
    property string promptKind: ""
    property string promptCode: ""
    property string message: ""
    property bool messageError: false
    property bool resultReceived: false
    property var forgetTarget: null

    implicitHeight: body.implicitHeight
    function tint(alpha) { return Qt.rgba(accent.r, accent.g, accent.b, alpha); }
    function stateRank(d) { return d.connected ? 0 : d.paired || d.bonded ? 1 : 2; }
    function deviceLabel(d) { return d.name || d.deviceName || d.address || "Устройство"; }
    function status(d) {
        if (d.connected) return d.batteryAvailable ? "Подключено · " + Math.round(d.battery * 100) + "%" : "Подключено";
        return d.paired || d.bonded ? "Сопряжено" : "Доступно для сопряжения";
    }
    function note(value, error) { message = value; messageError = error; }
    function startScan() {
        if (!canUse || busy || adapter.discovering || scanningAdapter) return;
        scanningAdapter = adapter;
        scanWaiting = true;
        scanningAdapter.discovering = true;
        scanWatch.start();
        scanTimer.restart();
        note("", false);
    }
    function stopScan() {
        if (scanningAdapter) scanningAdapter.discovering = false;
        scanningAdapter = null;
        scanWaiting = false;
        scanWatch.stop();
        scanTimer.stop();
    }
    function run(action, d) {
        if (busy || !canUse || !d || d.blocked || !d.dbusPath) return;
        stopScan();
        note("", false);
        forgetTarget = null;
        operation = action;
        deviceTarget = deviceLabel(d);
        resultReceived = false;
        bridge.exec(["python3", "-B", helper, action, d.dbusPath]);
    }
    function answer(ok, value) {
        if (!bridge.running) return;
        if (ok && promptKind === "passkey" && !/^[0-9]{1,6}$/.test(value)) {
            note("Код должен содержать от 1 до 6 цифр.", true); return;
        }
        if (ok && promptKind === "pin" && !/^[ -~]{1,16}$/.test(value)) {
            note("Введите PIN из 1–16 символов латиницы, цифр или знаков.", true); return;
        }
        note("", false);
        bridge.write(JSON.stringify({ok: ok, value: value || ""}) + "\n");
        pin.text = "";
        promptKind = "";
    }
    function cancel() {
        if (bridge.running && operation === "pair")
            bridge.write(JSON.stringify({cancel: true}) + "\n");
        promptKind = "";
        promptCode = "";
        pin.text = "";
    }
    function handleError(error) {
        const short = String(error || "").split(".").pop();
        switch (short) {
        case "cancelled":
        case "AuthenticationCanceled":
        case "AuthenticationRejected":
        case "Rejected": return "Сопряжение отменено или отклонено.";
        case "AuthenticationFailed": return "Не удалось подтвердить код. Переведите устройство в режим сопряжения и попробуйте снова.";
        case "AuthenticationTimeout":
        case "NoReply": return "Устройство не ответило вовремя.";
        case "NotReady": return "Bluetooth пока не готов.";
        case "DoesNotExist":
        case "UnknownObject": return "Устройство больше недоступно. Запустите поиск ещё раз.";
        case "NotAuthorized":
        case "AccessDenied": return "Нет разрешения на это действие.";
        case "InProgress": return "Устройство ещё выполняет предыдущую команду.";
        default:
            if (operation === "pair") return "Не удалось выполнить сопряжение. Проверьте режим сопряжения на устройстве.";
            if (operation === "connect") return "Не удалось подключиться. Проверьте, что устройство включено и находится рядом.";
            if (operation === "disconnect") return "Не удалось отключить устройство.";
            return "Не удалось удалить устройство.";
        }
    }
    readonly property string helper: {
        const url = decodeURIComponent(Qt.resolvedUrl("bluetooth-panel-agent.py").toString());
        return url.replace(/^file:\/\//, "");
    }

    Component.onDestruction: {
        stopScan();
        cancel();
    }
    onActiveChanged: if (!active) {
        stopScan();
        cancel();
        forgetTarget = null;
        note("", false);
    }
    onCanUseChanged: if (!canUse) {
        stopScan();
        cancel();
        forgetTarget = null;
    }
    Connections {
        target: bt.adapter
        function onDiscoveringChanged() {
            if (bt.adapter?.discovering) {
                bt.scanWaiting = false;
                scanWatch.stop();
            }
        }
    }
    Timer { id: scanWatch; interval: 3000; onTriggered: {
        if (!bt.adapter?.discovering) {
            bt.stopScan();
            bt.note("Не удалось начать поиск устройств.", true);
        }
    } }
    Timer { id: scanTimer; interval: 35000; onTriggered: bt.stopScan() }
    Process {
        id: bridge
        stdinEnabled: true
        stdout: SplitParser {
            onRead: line => {
                let response;
                try { response = JSON.parse(line); } catch (e) { return; }
                if (typeof response.ok === "boolean") {
                    bt.resultReceived = true;
                    if (!bt.active) return;
                    if (!response.ok) bt.note(bt.handleError(response.error), true);
                    else if (bt.operation === "pair") bt.note("Сопряжение завершено.", false);
                } else if (response.prompt && bt.active && bt.canUse) {
                    bt.promptCode = response.code || "";
                    bt.promptKind = response.prompt;
                    pin.text = "";
                    if (bt.promptKind === "pin" || bt.promptKind === "passkey") pin.forceActiveFocus();
                }
            }
        }
        onExited: (code, state) => {
            if (bt.active && !bt.resultReceived) bt.note("Не удалось связаться с Bluetooth.", true);
            bt.operation = "";
            bt.promptKind = "";
            bt.promptCode = "";
            pin.text = "";
        }
    }

    component Button: QQC.AbstractButton {
        id: button
        property bool selected: false
        property bool danger: false
        property int fontSize: 13
        hoverEnabled: true
        implicitWidth: Math.max(34, contentItem.implicitWidth + 18)
        implicitHeight: 32
        background: Rectangle {
            radius: 9
            color: button.down ? bt.tint(.29) : (button.hovered || button.activeFocus) ? bt.tint(.20)
                : button.selected ? bt.tint(.16) : "#12ffffff"
        }
        contentItem: Text {
            text: button.text
            textFormat: Text.PlainText
            color: button.danger ? "#ffb8be" : button.selected ? bt.accent : bt.textColor
            font.family: bt.fontFamily; font.pixelSize: button.fontSize
            horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
            opacity: button.enabled ? 1 : .45
            elide: Text.ElideRight
        }
    }

    Column {
        id: body
        width: parent.width
        spacing: 9
        RowLayout {
            width: parent.width
            height: 48
            spacing: 10
            Button { text: "‹"; fontSize: 22; Accessible.name: "Назад в Пункт управления"; onClicked: bt.back() }
            ColumnLayout {
                Layout.fillWidth: true; spacing: 2
                Text { text: "Bluetooth"; color: bt.textColor; font.family: bt.fontFamily; font.pixelSize: 20; font.weight: Font.DemiBold }
                Text {
                    Layout.fillWidth: true
                    text: bt.airplane ? "Режим полёта" : !bt.adapter ? "Адаптер недоступен" :
                          bt.adapter.state === BluetoothAdapterState.Blocked ? "Адаптер заблокирован" :
                          bt.canUse ? "Устройства поблизости" : "Выключен"
                    elide: Text.ElideRight
                    font.family: bt.fontFamily; font.pixelSize: 11; color: bt.muted
                }
            }
            QQC.Switch {
                id: power
                Layout.preferredWidth: 42; Layout.preferredHeight: 28
                enabled: !bt.airplane && !bt.busy && !!bt.adapter &&
                         (bt.adapter.state === BluetoothAdapterState.Enabled || bt.adapter.state === BluetoothAdapterState.Disabled)
                checked: !!bt.adapter?.enabled
                Accessible.name: "Питание Bluetooth"
                onToggled: if (enabled && bt.adapter) bt.adapter.enabled = checked
                indicator: Rectangle {
                    width: 40; height: 22; radius: 11; y: (power.height-height)/2
                    color: power.checked ? bt.tint(.55) : "#28ffffff"
                    opacity: power.enabled ? 1 : .45
                    border.width: power.activeFocus ? 1 : 0; border.color: bt.accent
                    Rectangle {
                        width: 16; height: 16; radius: 8; y: 3; x: power.checked ? 21 : 3
                        color: power.checked ? bt.accent : bt.textColor
                        Behavior on x { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
                    }
                }
            }
        }
        Rectangle { width: parent.width; height: 1; color: "#26dfe7ef" }

        ListView {
            id: list
            width: parent.width; clip: true; spacing: 3
            height: bt.canUse && count ? Math.min(194, count * 46 - 3) : 63
            visible: bt.canUse
            boundsBehavior: Flickable.StopAtBounds
            model: bt.canUse ? bt.devices : []
            QQC.ScrollBar.vertical: QQC.ScrollBar { policy: list.contentHeight > list.height ? QQC.ScrollBar.AsNeeded : QQC.ScrollBar.AlwaysOff }
            delegate: Item {
                id: row
                required property var modelData
                width: ListView.view.width - (ListView.view.contentHeight > ListView.view.height ? 7 : 0)
                height: 43
                readonly property bool saved: modelData.paired || modelData.bonded
                QQC.AbstractButton {
                    id: rowButton
                    width: row.saved ? parent.width - 35 : parent.width
                    height: parent.height
                    hoverEnabled: true
                    enabled: bt.canUse && !bt.busy && !row.modelData.pairing
                    Accessible.name: bt.deviceLabel(row.modelData) + " · " + bt.status(row.modelData)
                    onClicked: bt.run(row.modelData.connected ? "disconnect" : row.saved ? "connect" : "pair", row.modelData)
                    background: Rectangle {
                        radius: 9
                        color: rowButton.down ? bt.tint(.25) : rowButton.hovered || rowButton.activeFocus ?
                           bt.tint(.19) : row.modelData.connected ? bt.tint(.13) : "#0affffff"
                    }
                    Image {
                        anchors.left: parent.left; anchors.leftMargin: 9; anchors.verticalCenter: parent.verticalCenter
                        width: 16; height: 16; opacity: row.modelData.connected ? 1 : .72
                        source: Marks.icon("bluetooth")
                        layer.enabled: true
                        layer.effect: MultiEffect { colorization: 1; colorizationColor: "#f4f3ef" }
                        sourceSize.width: 24; sourceSize.height: 24
                    }
                    Column {
                        anchors { left: parent.left; leftMargin: 33; right: stateTag.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                        spacing: 2
                        Text {
                            width: parent.width; text: bt.deviceLabel(row.modelData); textFormat: Text.PlainText; elide: Text.ElideRight
                            color: bt.textColor; font.family: bt.fontFamily; font.pixelSize: 13; font.weight: Font.DemiBold
                        }
                        Text {
                            width: parent.width; text: bt.status(row.modelData); textFormat: Text.PlainText; elide: Text.ElideRight
                            color: bt.muted; font.family: bt.fontFamily; font.pixelSize: 10
                        }
                    }
                    Text {
                        id: stateTag
                        anchors.right: parent.right; anchors.rightMargin: 9; anchors.verticalCenter: parent.verticalCenter
                        text: row.modelData.connected ? (rowButton.hovered ? "Отключить" : "✓") : row.saved ? (rowButton.hovered ? "Подключить" : "›") : "Сопрячь"
                        color: bt.accent; font.family: bt.fontFamily; font.pixelSize: 11
                    }
                }
                Button {
                    anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    width: 31; text: "⋯"; visible: row.saved
                    enabled: bt.canUse && !bt.busy
                    Accessible.name: "Забыть " + bt.deviceLabel(row.modelData)
                    onClicked: bt.forgetTarget = row.modelData
                }
            }
            Text {
                anchors.centerIn: parent; width: parent.width
                visible: list.count === 0
                text: bt.scanWaiting || bt.adapter?.discovering ? "Ищу устройства поблизости…" : "Нет устройств. Включите режим сопряжения."
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignHCenter
                color: bt.muted; font.family: bt.fontFamily; font.pixelSize: 12
            }
        }

        Column {
            width: parent.width
            visible: bt.promptKind !== "" || !!bt.forgetTarget
            spacing: 6
            Text {
                width: parent.width; wrapMode: Text.Wrap; textFormat: Text.PlainText
                text: bt.forgetTarget ? "Забыть «" + bt.deviceLabel(bt.forgetTarget) + "»?" :
                    bt.promptKind === "compare" ? "Сверьте код на «" + bt.deviceTarget + "»: " + bt.promptCode :
                    bt.promptKind === "display" ? "Введите код на «" + bt.deviceTarget + "»: " + bt.promptCode :
                    bt.promptKind === "authorize" ? "Подтвердить сопряжение с «" + bt.deviceTarget + "»?" :
                    "Введите код для «" + bt.deviceTarget + "»"
                color: bt.textColor; font.family: bt.fontFamily; font.pixelSize: 13
            }
            QQC.TextField {
                id: pin
                width: parent.width; height: 31
                visible: bt.promptKind === "pin" || bt.promptKind === "passkey"
                placeholderText: bt.promptKind === "passkey" ? "До 6 цифр" : "PIN"
                color: bt.textColor
                echoMode: TextInput.Password
                font.family: bt.fontFamily
                inputMethodHints: Qt.ImhHiddenText | Qt.ImhSensitiveData | Qt.ImhNoPredictiveText
                maximumLength: bt.promptKind === "passkey" ? 6 : 16
                background: Rectangle { radius: 8; color: "#21ffffff"; border.color: pin.activeFocus ? bt.accent : "#23ffffff" }
                onAccepted: bt.answer(true, text)
            }
            Row {
                spacing: 6
                Button {
                    text: bt.forgetTarget ? "Забыть" : bt.promptKind === "compare" ? "Код совпадает" :
                          bt.promptKind === "authorize" ? "Подтвердить" : "Продолжить"
                    visible: bt.promptKind !== "display"
                    selected: !bt.forgetTarget; danger: !!bt.forgetTarget
                    onClicked: if (bt.forgetTarget) bt.run("forget", bt.forgetTarget); else bt.answer(true, pin.text)
                }
                Button {
                    text: bt.promptKind === "compare" ? "Не совпадает" : "Отмена"
                    onClicked: if (bt.forgetTarget) bt.forgetTarget = null; else if (bt.promptKind === "display") bt.cancel(); else bt.answer(false, "")
                }
            }
        }

        Text {
            width: parent.width; visible: text.length > 0
            text: bt.message || (bt.busy && !bt.promptKind ?
                (bt.operation === "pair" ? "Сопряжение" : bt.operation === "connect" ? "Подключение" :
                    bt.operation === "disconnect" ? "Отключение" : "Удаление") + " · " + bt.deviceTarget : "")
            textFormat: Text.PlainText; wrapMode: Text.Wrap
            color: bt.messageError ? "#ffb8be" : bt.muted
            font.family: bt.fontFamily; font.pixelSize: 11
        }

        Button {
            width: parent.width; visible: bt.canUse
            text: bt.scanningAdapter ? "Остановить поиск" : bt.adapter?.discovering ? "Ищу устройства…" : "Найти устройства"
            enabled: !bt.busy && (!bt.adapter?.discovering || !!bt.scanningAdapter)
            selected: !!bt.scanningAdapter
            onClicked: if (bt.scanningAdapter) bt.stopScan(); else bt.startScan()
        }
        Text {
            width: parent.width; visible: !bt.canUse
            horizontalAlignment: Text.AlignHCenter
            text: !bt.adapter ? "Проверьте доступность адаптера Bluetooth." :
                  bt.airplane ? "Bluetooth недоступен в режиме полёта." : "Включите Bluetooth, чтобы увидеть устройства."
            wrapMode: Text.Wrap
            color: bt.muted; font.family: bt.fontFamily; font.pixelSize: 12
        }
    }
}
