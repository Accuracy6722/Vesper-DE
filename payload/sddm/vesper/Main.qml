import QtQuick
import QtQuick.Controls.Basic as C

Item {
    id: screen
    width: 1920
    height: 1080
    property date clock: new Date()
    property bool busy: false
    property string notice: ""
    readonly property string initialUser: userModel.lastUser || ""
    function unlock() {
        if (busy || !account.text.trim() || !secret.text || sessions.currentIndex < 0) return
        busy = true
        notice = "Вход…"
        sddm.login(account.text.trim(), secret.text, sessions.currentIndex)
        secret.clear()
    }

    Timer { interval: 1000; repeat: true; running: true; onTriggered: screen.clock = new Date() }
    Connections {
        target: sddm
        function onLoginFailed() {
            screen.busy = false
            screen.notice = "Не удалось войти. Проверь пароль и раскладку."
            secret.forceActiveFocus()
        }
        function onLoginSucceeded() { screen.notice = "Запускается Hyprland…" }
    }

    Rectangle { anchors.fill: parent; color: "#101119" }
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0; color: "#bf0b0c13" }
            GradientStop { position: 0.44; color: "#400b0c13" }
            GradientStop { position: 1; color: "#ce0b0c13" }
        }
    }

    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.max(12, Math.round(screen.height * 0.105) - 22)
        text: Qt.locale("ru_RU").toString(screen.clock, "dddd, d MMMM")
        color: "#f3eef5"
        font.pixelSize: Math.min(20, screen.height * 0.029)
        font.weight: Font.Medium
    }
    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.round(screen.height * 0.105) + 2
        text: Qt.formatTime(screen.clock, "hh:mm")
        color: "#f8f3fa"
        font.pixelSize: Math.min(84, screen.height * 0.105)
        font.weight: Font.DemiBold
        font.letterSpacing: -3
    }

    Item {
        id: card
        width: Math.min(400, screen.width - 36)
        height: 290
        x: Math.round((screen.width - width) / 2)
        y: Math.min(screen.height - height - 70, Math.max(Math.round(screen.height * 0.49), Math.round(screen.height * 0.24)))
        Rectangle {
            anchors.fill: parent
            radius: 30
            border.color: "#65ffffff"
            gradient: Gradient {
                GradientStop { position: 0; color: "#bc33323c" }
                GradientStop { position: 0.34; color: "#d21a1b24" }
                GradientStop { position: 1; color: "#ed11131b" }
            }
        }
        Rectangle {
            x: 41; y: 1; width: parent.width - 82; height: 1
            color: "#70ffffff"
        }

        Column {
            anchors.fill: parent
            anchors.margins: 25
            spacing: 10
            Image {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 28; height: 30
                source: "vesper-mark.svg"
                fillMode: Image.PreserveAspectFit
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Vesper"
                color: "#f8f7fb"
                font.pixelSize: 24
                font.weight: Font.DemiBold
            }
            C.TextField {
                id: account
                objectName: "loginAccount"
                width: parent.width; height: 39
                text: screen.initialUser
                placeholderText: "Имя пользователя"
                placeholderTextColor: "#bec0cb"
                color: "#f9f8fb"
                leftPadding: 13
                inputMethodHints: Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
                background: Rectangle { radius: 12; color: "#620a0c13"; border.color: account.activeFocus ? "#aaffffff" : "#39ffffff" }
                onAccepted: secret.forceActiveFocus()
            }
            C.TextField {
                id: secret
                objectName: "loginPassword"
                width: parent.width; height: 43
                focus: true
                placeholderText: "Пароль"
                placeholderTextColor: "#bfc0cc"
                color: "#fbf9fc"
                leftPadding: 13
                rightPadding: 51
                echoMode: TextInput.Password
                selectByMouse: false
                inputMethodHints: Qt.ImhHiddenText | Qt.ImhSensitiveData | Qt.ImhNoPredictiveText
                background: Rectangle { radius: 12; color: "#620a0c13"; border.color: secret.activeFocus ? "#aaffffff" : "#39ffffff" }
                onAccepted: screen.unlock()
                C.Button {
                    objectName: "loginSubmit"
                    anchors.right: parent.right; anchors.rightMargin: 5
                    anchors.verticalCenter: parent.verticalCenter
                    width: 36; height: 33
                    text: "➜"
                    enabled: !screen.busy && account.text.trim().length > 0 && secret.length > 0
                    contentItem: Text { text: parent.text; color: parent.enabled ? "#fffaff" : "#82818e"; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter; font.pixelSize: 18 }
                    background: Rectangle { radius: 12; color: parent.hovered && parent.enabled ? "#66ffffff" : "#2affffff"; border.color: "#38ffffff" }
                    onClicked: screen.unlock()
                }
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                width: parent.width
                text: screen.notice || "Вход в рабочий стол"
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                color: screen.notice && !screen.busy ? "#ffc2cb" : "#c5c6d3"
                font.pixelSize: 12
            }
        }
    }

    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 24
        spacing: 9
        C.ComboBox {
            id: sessions
            objectName: "loginSession"
            width: 186; height: 34
            model: sessionModel
            textRole: "name"
            currentIndex: Math.max(0, sessionModel.lastIndex)
            Component.onCompleted: {
                const preferred = find("Vesper", Qt.MatchExactly)
                const i = preferred >= 0 ? preferred : find("Hyprland", Qt.MatchExactly)
                if (i >= 0) currentIndex = i
            }
            contentItem: Text {
                text: sessions.displayText; leftPadding: 11; rightPadding: 20
                color: "#f5f4fa"; font.pixelSize: 13; elide: Text.ElideRight
                verticalAlignment: Text.AlignVCenter
            }
            indicator: Text { x: sessions.width - 21; y: 6; text: "⌄"; color: "#dbdce8"; font.pixelSize: 15 }
            background: Rectangle { radius: 15; color: "#ab21232d"; border.color: "#48ffffff" }
            delegate: C.ItemDelegate {
                required property string name
                required property int index
                width: sessions.width; height: 35
                highlighted: sessions.highlightedIndex === index
                contentItem: Text { text: name; color: "#f6f7fb"; font.pixelSize: 13; verticalAlignment: Text.AlignVCenter }
                background: Rectangle { radius: 8; color: parent.highlighted ? "#3dffffff" : "transparent" }
            }
            popup.background: Rectangle { color: "#ee20222c"; radius: 12; border.color: "#58ffffff" }
        }
        C.Button {
            id: power
            text: "Питание"
            width: 96; height: 34
            contentItem: Text { text: power.text; color: "#f5f4fa"; font.pixelSize: 13; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter }
            background: Rectangle { radius: 15; color: power.hovered ? "#d1383b47" : "#ab21232d"; border.color: "#48ffffff" }
            onClicked: powerMenu.open()
            C.Menu {
                id: powerMenu
                y: -height - 7
                width: 168
                background: Rectangle { radius: 13; color: "#f020222c"; border.color: "#65ffffff" }
                C.MenuItem {
                    id: restartEntry
                    enabled: sddm.canReboot; text: "Перезагрузить"
                    contentItem: Text { text: restartEntry.text; color: "#f5f4fa"; verticalAlignment: Text.AlignVCenter }
                    background: Rectangle { radius: 8; color: restartEntry.highlighted ? "#3dffffff" : "transparent" }
                    onTriggered: sddm.reboot()
                }
                C.MenuItem {
                    id: shutdownEntry
                    enabled: sddm.canPowerOff; text: "Выключить"
                    contentItem: Text { text: shutdownEntry.text; color: "#f5f4fa"; verticalAlignment: Text.AlignVCenter }
                    background: Rectangle { radius: 8; color: shutdownEntry.highlighted ? "#3dffffff" : "transparent" }
                    onTriggered: sddm.powerOff()
                }
            }
        }
    }
    Component.onCompleted: (account.text ? secret : account).forceActiveFocus()
}
