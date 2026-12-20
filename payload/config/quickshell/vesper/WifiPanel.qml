pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC
import Quickshell.Io
import Quickshell.Networking

Item {
    id: wifi
    property color accent: "#b4c9f1"
    property color muted: "#a9afbc"
    property color textColor: "#f0f3f8"
    property string typeface: "IBM Plex Sans"
    property int maximumPanelHeight: 470
    property bool active: false
    property bool airplane: false
    signal back()

    readonly property string backendPath: decodeURIComponent(Qt.resolvedUrl("wifi-backend.py").toString().replace(/^file:\/\//, ""))
    property var backendCommand: ["python3", backendPath]
    property var networks: []
    property string snapshot: ""
    property bool initialized: false
    property bool scanWhenReady: false
    property bool hardwareEnabled: true
    property bool available: true
    property bool radioOn: Networking.wifiEnabled
    property string selectedKey: ""
    readonly property var selected: networks.find(n => n.key === selectedKey) || null
    property bool askForPassword: false
    property bool showPassword: false
    property bool preferredAuto: true
    property string pending: ""
    property var pendingOptions: ({})
    property int requestId: 0
    property bool busy: pending !== "" && pending !== "list"
    property bool canOperate: radioOn && available && !airplane
    property string errorMessage: ""
    readonly property var visibleNetworks: canOperate ? networks : []
    readonly property int summaryCount: visibleNetworks.filter(n => n.inRange !== false).length
    readonly property var activeNetwork: visibleNetworks.find(n => n.active) || null

    implicitHeight: Math.min(maximumPanelHeight, 468)
    function tint(a) { return Qt.rgba(accent.r, accent.g, accent.b, a) }
    function clean(s) {
        return String(s || "").replace(/[\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]/g, "�");
    }
    function clearSelection() {
        selectedKey = "";
        askForPassword = false;
        showPassword = false;
        passwordInput.clear();
    }
    function refresh() {
        if (active && helper.running && pending === "") request("list");
    }
    function request(op, options = {}) {
        if (!helper.running || (pending !== "" && !(pending === "list" && op !== "list"))) return false;
        if (op !== "list") scanWhenReady = false;
        pending = op;
        pendingOptions = { key: options.key || "" };
        options.op = op;
        options.id = ++requestId;
        guard.restart();
        helper.write(JSON.stringify(options) + "\n");
        return true;
    }
    function applySnapshot(result, periodic) {
        if (typeof result.available === "boolean") available = result.available;
        if (typeof result.hardwareEnabled === "boolean") hardwareEnabled = result.hardwareEnabled;
        if (!Array.isArray(result.networks)) return false;
        const data = JSON.stringify(result.networks);
        if (data !== snapshot) {
            if (periodic && list.moving) return true;
            const oldScroll = Math.max(0, list.contentY - list.originY);
            snapshot = data;
            networks = result.networks;
            if (oldScroll > 0) Qt.callLater(() => {
                if (!list.moving) list.contentY = list.originY + Math.min(oldScroll, Math.max(0, list.contentHeight - list.height));
            });
            if (selectedKey && !selected) clearSelection();
        }
        return true;
    }
    function receive(line) {
        let result;
        try { result = JSON.parse(line); } catch (_) { return; }
        if (!result || pending === "" || result.id !== requestId) return;
        guard.stop();
        const op = pending;
        const key = pendingOptions.key;
        pending = "";
        pendingOptions = ({});
        initialized = true;
        const hasSnapshot = applySnapshot(result, op === "list");
        if (!active) return;
        if (!result.ok) {
            errorMessage = clean(result.error) || "Не удалось выполнить действие.";
            if (op === "connect" && result.needsPassword && selectedKey === key) {
                askForPassword = true;
                showPassword = false;
                Qt.callLater(() => { if (passwordInput.visible && wifi.active) passwordInput.forceActiveFocus(); });
            }
        } else if (op !== "list") {
            errorMessage = "";
            if (op === "connect" && selectedKey === key) {
                askForPassword = false;
                showPassword = false;
                passwordInput.clear();
            }
        }
        if (op !== "list" && !hasSnapshot) refresh();
        if (op === "list" && scanWhenReady && canOperate && result.ok) scanOnOpening.restart();
    }
    function selectNetwork(network) {
        if (!canOperate || busy) return;
        errorMessage = "";
        if (selectedKey === network.key) {
            clearSelection();
            return;
        }
        clearSelection();
        selectedKey = network.key;
        preferredAuto = true;
        askForPassword = (network.requiresPassword ?? network.secured) && !network.saved && !network.active && network.supported !== false;
        if (askForPassword) Qt.callLater(() => { if (passwordInput.visible && active) passwordInput.forceActiveFocus(); });
    }
    function submit() {
        const network = selected;
        if (!network || !canOperate || busy || (!network.saved && network.supported === false) ||
                (network.inRange === false && !network.hidden) || (askForPassword && !passwordInput.length)) return;
        errorMessage = "";
        const options = { key: network.key, auto: preferredAuto };
        if (askForPassword) options.password = passwordInput.text;
        if (request("connect", options)) {
            passwordInput.clear();
            showPassword = false;
        }
    }

    onActiveChanged: {
        if (active) {
            errorMessage = "";
            scanWhenReady = true;
            if (!helper.running) helper.running = true;
            else refresh();
        } else {
            scanOnOpening.stop();
            scanWhenReady = false;
            clearSelection();
            errorMessage = "";
        }
    }
    onRadioOnChanged: {
        if (!radioOn) clearSelection();
        errorMessage = "";
        if (active) { scanWhenReady = radioOn; refresh(); }
    }
    onAirplaneChanged: if (airplane) clearSelection(); else if (active) refresh();

    Process {
        id: helper
        command: wifi.backendCommand
        stdinEnabled: true
        stdout: SplitParser { onRead: data => wifi.receive(data) }
        onStarted: { if (wifi.active) wifi.request("list"); }
        onExited: {
            wifi.pending = "";
            wifi.pendingOptions = ({});
            guard.stop();
            if (wifi.active && !wifi.errorMessage) wifi.errorMessage = "Служба Wi‑Fi недоступна. Открой раздел заново.";
        }
    }
    Timer {
        id: scanOnOpening
        interval: 180
        onTriggered: {
            if (wifi.active && wifi.canOperate && wifi.scanWhenReady && !wifi.selected)
                wifi.request("rescan");
            wifi.scanWhenReady = false;
        }
    }
    Timer {
        id: guard
        interval: 51000
        onTriggered: {
            wifi.pending = "";
            wifi.pendingOptions = ({});
            wifi.initialized = true;
            wifi.errorMessage = "Нет ответа от службы Wi‑Fi. Обнови список.";
            helper.running = false;
        }
    }
    Timer {
        interval: 2600
        repeat: true
        running: wifi.active
        onTriggered: if (!wifi.busy) wifi.refresh()
    }

    component Caption: Text {
        font.family: wifi.typeface
        color: wifi.textColor
        font.pixelSize: 13
        textFormat: Text.PlainText
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }
    component SoftButton: QQC.AbstractButton {
        id: control
        property bool prominent: false
        property bool square: false
        implicitWidth: square ? 33 : Math.max(54, inner.implicitWidth + 18)
        implicitHeight: 33
        hoverEnabled: true
        focusPolicy: Qt.StrongFocus
        Accessible.name: text
        opacity: enabled ? 1 : .47
        background: Rectangle {
            radius: 10
            color: control.down ? wifi.tint(.31) : control.hovered || control.activeFocus ? wifi.tint(.22) : control.prominent ? wifi.tint(.14) : "#12ffffff"
            border.width: control.activeFocus ? 1 : 0
            border.color: wifi.tint(.59)
        }
        contentItem: Caption {
            id: inner
            text: control.text
            color: wifi.textColor
            font.pixelSize: control.square ? 19 : 12
            font.weight: Font.DemiBold
            horizontalAlignment: Text.AlignHCenter
        }
    }
    component Toggle: QQC.AbstractButton {
        id: toggle
        property bool chosen: false
        implicitWidth: 42
        implicitHeight: 26
        hoverEnabled: true
        focusPolicy: Qt.StrongFocus
        opacity: enabled ? 1 : .48
        Accessible.role: Accessible.CheckBox
        Accessible.checkable: true
        Accessible.checked: toggle.chosen
        background: Rectangle {
            anchors.centerIn: parent
            width: 40; height: 23; radius: height / 2
            color: toggle.chosen ? wifi.tint(.42) : toggle.hovered ? "#32ffffff" : "#23ffffff"
            border.width: 1
            border.color: toggle.activeFocus ? wifi.accent : toggle.chosen ? wifi.tint(.48) : "#22ffffff"
            Rectangle {
                x: toggle.chosen ? 21 : 4
                anchors.verticalCenter: parent.verticalCenter
                width: 15; height: 15; radius: height / 2
                color: toggle.chosen ? wifi.textColor : "#a8acb7"
                Behavior on x { NumberAnimation { duration: 125; easing.type: Easing.OutCubic } }
            }
        }
    }
    component SignalBars: Item {
        id: bars
        property int level: 0
        property bool selected: false
        width: 17; height: 16
        Row {
            anchors.bottom: parent.bottom
            spacing: 2
            Repeater {
                model: 4
                Rectangle {
                    required property int index
                    width: 3; height: 4 + index * 3; radius: 1
                    y: 13 - height
                    color: index < bars.level ? (bars.selected ? wifi.accent : wifi.textColor) : "#38ffffff"
                }
            }
        }
    }

    Item {
        id: header
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: 48
        SoftButton {
            id: backButton
            text: "‹"; square: true
            Accessible.name: "Назад в Пункт управления"
            anchors.verticalCenter: parent.verticalCenter
            onClicked: wifi.back()
        }
        Column {
            anchors { left: backButton.right; leftMargin: 10; right: radio.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
            spacing: 1
            Caption { width: parent.width; height: 24; text: "Wi‑Fi"; font.pixelSize: 21; font.weight: Font.DemiBold }
            Caption {
                width: parent.width; height: 16; color: wifi.muted; font.pixelSize: 11
                text: wifi.airplane ? "Режим полёта" : !wifi.available ? "Адаптер недоступен" : !wifi.hardwareEnabled ? "Адаптер заблокирован" : !wifi.radioOn ? "Выключен" :
                      wifi.activeNetwork ? "Подключено · " + wifi.clean(wifi.activeNetwork.name) : "Нет подключения"
            }
        }
        Toggle {
            id: radio
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            chosen: wifi.radioOn
            enabled: wifi.available && wifi.hardwareEnabled && !wifi.airplane && !wifi.busy
            Accessible.name: "Включить Wi‑Fi"
            onClicked: Networking.wifiEnabled = !wifi.radioOn
        }
    }
    Rectangle {
        id: line
        anchors { top: header.bottom; left: parent.left; right: parent.right; topMargin: 7 }
        height: 1; color: "#24e2e8fa"
    }
    Item {
        id: listHeader
        anchors { top: line.bottom; left: parent.left; right: parent.right; topMargin: 8 }
        height: 31
        Caption {
            anchors { left: parent.left; leftMargin: 3; right: scanButton.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
            text: wifi.pending === "rescan" ? "Сканирование…" : wifi.canOperate && wifi.initialized ?
                  "Доступные сети · " + wifi.summaryCount : "Доступные сети"
            font.pixelSize: 11; font.weight: Font.DemiBold; color: wifi.muted
        }
        SoftButton {
            id: scanButton
            objectName: "wifiScan"
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            height: 28
            text: "Обновить"
            enabled: wifi.canOperate && !wifi.busy
            onClicked: {
                wifi.errorMessage = "";
                if (!helper.running) { wifi.scanWhenReady = true; helper.running = true; }
                else wifi.request("rescan");
            }
        }
    }
    ListView {
        id: list
        objectName: "wifiNetworkList"
        anchors {
            top: listHeader.bottom; topMargin: 6
            bottom: editCard.visible ? editCard.top : errorBox.visible ? errorBox.top : parent.bottom
            bottomMargin: editCard.visible || errorBox.visible ? 7 : 0
            left: parent.left; right: parent.right
        }
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        spacing: 2
        model: wifi.visibleNetworks
        QQC.ScrollBar.vertical: QQC.ScrollBar { policy: QQC.ScrollBar.AsNeeded }
        delegate: QQC.AbstractButton {
            id: row
            required property var modelData
            width: list.width - (list.contentHeight > list.height + 1 ? 9 : 0)
            height: 44
            hoverEnabled: true
            focusPolicy: Qt.StrongFocus
            enabled: !wifi.busy
            Accessible.name: title.text + ", " + detail.text
            readonly property bool expanded: wifi.selectedKey === modelData.key
            background: Rectangle {
                radius: 9
                color: row.down ? wifi.tint(.26) : row.hovered || row.activeFocus ? wifi.tint(.18) : row.expanded ? wifi.tint(.14) : row.modelData.active ? wifi.tint(.085) : "transparent"
                border.width: row.expanded || row.activeFocus ? 1 : 0
                border.color: wifi.tint(.29)
            }
            SignalBars {
                id: signal
                x: 10
                anchors.verticalCenter: parent.verticalCenter
                level: row.modelData.inRange === false ? 0 : Math.max(1, Math.min(4, Math.ceil(Number(row.modelData.strength || 0) / 25)))
                selected: row.modelData.active
            }
            Column {
                anchors { left: signal.right; leftMargin: 9; right: affordance.left; rightMargin: 7; verticalCenter: parent.verticalCenter }
                spacing: 1
                Caption {
                    id: title
                    width: parent.width; height: 17
                    text: wifi.clean(row.modelData.name) || "Без имени"
                    font.weight: row.modelData.active ? Font.DemiBold : Font.Normal
                }
                Caption {
                    id: detail
                    width: parent.width; height: 13
                    font.pixelSize: 10
                    color: row.modelData.active ? wifi.accent : wifi.muted
                    text: row.modelData.active ? "Подключено" : row.modelData.inRange === false ? "Сохранена · вне зоны доступа" :
                          row.modelData.saved ? "Сохранена" : row.modelData.secured ? wifi.clean(row.modelData.security) || "Защищена" : "Открытая сеть"
                }
            }
            Caption {
                id: affordance
                anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                font.pixelSize: 16
                text: row.modelData.active ? "✓" : row.expanded ? "⌄" : "›"
                color: row.modelData.active || row.expanded ? wifi.accent : wifi.muted
            }
            onClicked: wifi.selectNetwork(modelData)
        }
    }
    Caption {
        anchors.centerIn: list
        width: Math.max(0, list.width - 22)
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        elide: Text.ElideNone
        visible: list.count === 0
        color: wifi.muted
        text: wifi.airplane ? "Выключи режим полёта, чтобы найти сети." : !wifi.available ? "Адаптер Wi‑Fi не найден." : !wifi.hardwareEnabled ? "Адаптер заблокирован аппаратно." :
              !wifi.radioOn ? "Включи Wi‑Fi, чтобы найти сети." : !wifi.initialized && !wifi.errorMessage ? "Загрузка списка…" :
              "Сети не найдены. Попробуй обновить список."
    }

    Rectangle {
        id: editCard
        readonly property bool explicitUnsupported: !!wifi.selected && !wifi.selected.saved && wifi.selected.supported === false
        readonly property bool outOfRange: !!wifi.selected && wifi.selected.inRange === false && !wifi.selected.hidden
        readonly property bool hasAuto: !!wifi.selected && (wifi.selected.saved || !explicitUnsupported)
        visible: wifi.canOperate && !!wifi.selected
        anchors {
            left: parent.left; right: parent.right
            bottom: errorBox.visible ? errorBox.top : parent.bottom
            bottomMargin: errorBox.visible ? 7 : 0
        }
        height: details.implicitHeight + 20
        radius: 13
        color: "#13e6eaff"
        border.width: 1
        border.color: wifi.tint(.24)
        Column {
            id: details
            anchors { top: parent.top; left: parent.left; right: parent.right; margins: 10 }
            spacing: 6
            Caption {
                width: parent.width; height: 18; font.weight: Font.DemiBold
                text: wifi.clean(wifi.selected?.name) || "Сеть Wi‑Fi"
            }
            Caption {
                visible: editCard.explicitUnsupported || editCard.outOfRange
                width: parent.width; height: 16; color: wifi.muted; font.pixelSize: 11
                text: editCard.outOfRange ? "Сеть сейчас вне зоны доступа." : "Этот тип сети требует готового профиля."
            }
            Item {
                visible: wifi.askForPassword && !editCard.outOfRange
                width: parent.width; height: 34
                QQC.TextField {
                    id: passwordInput
                    objectName: "wifiPassword"
                    anchors { left: parent.left; top: parent.top; bottom: parent.bottom; right: reveal.left; rightMargin: 6 }
                    color: wifi.textColor
                    placeholderTextColor: wifi.muted
                    selectionColor: wifi.tint(.60)
                    font.family: wifi.typeface
                    font.pixelSize: 13
                    echoMode: wifi.showPassword ? TextInput.Normal : TextInput.Password
                    passwordMaskDelay: 0
                    selectByMouse: true
                    inputMethodHints: Qt.ImhHiddenText | Qt.ImhSensitiveData | Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
                    maximumLength: 128
                    enabled: !wifi.busy
                    placeholderText: "Пароль сети"
                    Accessible.name: "Пароль сети Wi‑Fi"
                    background: Rectangle {
                        radius: 8; color: "#28000000"
                        border.width: 1; border.color: passwordInput.activeFocus ? wifi.tint(.67) : "#22ffffff"
                    }
                    onAccepted: wifi.submit()
                }
                SoftButton {
                    id: reveal
                    objectName: "wifiShowPassword"
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    text: wifi.showPassword ? "Скрыть" : "Показать"
                    enabled: !wifi.busy
                    onClicked: { wifi.showPassword = !wifi.showPassword; passwordInput.forceActiveFocus(); }
                }
            }
            Item {
                visible: editCard.hasAuto
                width: parent.width; height: 28
                Caption {
                    anchors { left: parent.left; right: autoSwitch.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
                    text: "Подключаться автоматически"
                    font.pixelSize: 12
                }
                Toggle {
                    id: autoSwitch
                    objectName: "wifiAutoconnect"
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    chosen: wifi.selected?.saved ? !!wifi.selected.autoconnect : wifi.preferredAuto
                    enabled: !wifi.busy
                    Accessible.name: "Подключаться автоматически"
                    onClicked: {
                        if (wifi.selected?.saved) {
                            wifi.errorMessage = "";
                            wifi.request("autoconnect", {key: wifi.selected.key, enabled: !chosen});
                        } else wifi.preferredAuto = !wifi.preferredAuto;
                    }
                }
            }
            Item {
                visible: !editCard.explicitUnsupported && (!editCard.outOfRange || !!wifi.selected?.active)
                width: parent.width; height: 33
                SoftButton {
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    objectName: "wifiConnect"
                    prominent: !wifi.selected?.active
                    text: wifi.pending === "connect" ? "Подключение…" : wifi.pending === "disconnect" ? "Отключение…" :
                          wifi.selected?.active ? "Отключиться" : "Подключиться"
                    enabled: !wifi.busy && (!wifi.askForPassword || passwordInput.length > 0)
                    onClicked: {
                        if (wifi.selected?.active) {
                            wifi.errorMessage = "";
                            wifi.request("disconnect", {key: wifi.selected.key});
                        } else wifi.submit();
                    }
                }
            }
        }
    }
    Rectangle {
        id: errorBox
        visible: wifi.errorMessage !== ""
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: message.implicitHeight + 14
        radius: 9
        color: "#21ffa4a6"
        border.width: 1; border.color: "#31ffa4a6"
        Caption {
            id: message
            x: 8; y: 7
            width: parent.width - 16
            font.pixelSize: 11
            wrapMode: Text.Wrap
            maximumLineCount: 2
            color: "#ffd1d5"
            text: wifi.errorMessage
        }
    }
}

