import QtQuick
import QtQuick.Effects
import "marks.js" as Marks
import QtQuick.Controls as QQC
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "layout.js" as Metrics

FloatingWindow {
    id: win
    required property color accent
    required property string typeface
    required property var values
    required property bool saving
    required property string saveError
    required property string osName
    required property string osPrettyName
    required property int battery
    required property bool charging
    property int page: 0
    property bool resetArmed: false
    signal dismissed()
    signal pageRequested(int page)
    signal change(string key, string value)
    signal resetPreferences()
    signal openSection(string name)
    signal power(string action)

    title: "Настройки Vesper"
    color: "#17181d"
    visible: true
    implicitWidth: Metrics.fit(Metrics.choose(screen,730,860,1000),Metrics.width(screen),34,34)
    implicitHeight: Metrics.fit(Metrics.choose(screen,564,650,750),Metrics.height(screen),44,44)
    minimumSize: Qt.size(445,360)
    maximumSize: Qt.size(implicitWidth,implicitHeight)
    onClosed: dismissed()

    readonly property color ink: "#f2f2f7"
    readonly property color muted: "#a9afbf"
    readonly property color rule: "#22e1e4f5"
    readonly property var pages: [
      {name:"Оформление",icon:"sun", lead:"Обои, док и анимации"},
      {name:"Окна и жесты",icon:"work", lead:"Поведение окон и тачпада"},
      {name:"Клавиши",icon:"terminal", lead:"Основные действия и полная справка"},
      {name:"Экран",icon:"apps", lead:"Подключённые дисплеи и масштаб"},
      {name:"Подключения",icon:"wifi", lead:"Сеть, Bluetooth, звук и уведомления"},
      {name:"Питание",icon:"battery", lead:"Батарея и действия с сеансом"}
    ]

    property var displays: []
    property string selectedDisplay: ""
    property var pending: null
    property string displayError: ""
    property double now: Date.now()
    readonly property int secondsLeft: pending ? Math.max(0, Math.ceil((pending.expiresAt-now)/1000)) : 0
    readonly property var monitor: displays.find(d=>d.name===selectedDisplay) || displays[0] || null
    property string displayVerb: ""
    function showDisplay(verb,args) {
        if (displayRun.running) return;
        displayVerb = verb;
        if (verb !== "status") displayError = "";
        displayRun.command = [Quickshell.shellPath("display-settings"),verb,...args];
        displayRun.running = true;
    }
    onPageChanged: {
        view.contentY = 0;
        if (page === 3) Qt.callLater(()=>showDisplay("status",[]));
    }
    Process {
        id: displayRun
        stdout: StdioCollector { id: displayReply }
        onExited: (code,_status) => {
            try {
                const state = JSON.parse(displayReply.text);
                if (state.ok === false) {
                    win.displayError = state.error || "Дисплей не ответил";
                    if (Array.isArray(state.monitors)) win.displays = state.monitors;
                    if (Object.prototype.hasOwnProperty.call(state,"pending")) win.pending = state.pending;
                    return;
                }
                win.displays = state.monitors || [];
                if (!win.displays.some(d=>d.name===win.selectedDisplay)) win.selectedDisplay = win.displays[0]?.name || "";
                win.pending = state.pending || null;
                win.now = Date.now();
                if (win.displayVerb !== "status") win.displayError = "";
            } catch (_) {
                win.displayError = "Не удалось получить параметры экрана";
            }
        }
    }
    Connections { target: Quickshell; function onScreensChanged() { if (win.page===3) win.showDisplay("status",[]); } }
    Timer {
        repeat: true; running: (win.page === 3 && !win.displays.length) || !!win.pending; interval: 1000
        onTriggered: { win.now=Date.now(); if (win.page===3 || win.pending) win.showDisplay("status",[]); }
    }

    Rectangle {
        id: body
        anchors.fill: parent
        color: "#18191f"; radius: 15
        border.color: win.rule; border.width: 1
        readonly property bool compact: width < 670
        focus: true
        Shortcut { sequence: "Escape"; onActivated: if (win.pending) win.showDisplay("revert",[win.pending.token]); else win.dismissed() }

        component Txt: Text {
            color: win.ink
            font.family: win.typeface
            font.pixelSize: 13
            textFormat: Text.PlainText
            verticalAlignment: Text.AlignVCenter
        }
        component SoftButton: QQC.AbstractButton {
            id: soft
            property bool selected: false
            property bool primary: false
            property int pad: 11
            implicitHeight: 34
            implicitWidth: caption.implicitWidth + pad*2
            hoverEnabled: true
            Accessible.name: text
            background: Rectangle {
                radius: 8
                color: soft.primary ? Qt.tint("#343640",Qt.rgba(win.accent.r,win.accent.g,win.accent.b,.22)) :
                    soft.selected ? Qt.tint("#282a32",Qt.rgba(win.accent.r,win.accent.g,win.accent.b,.17)) :
                    soft.hovered || soft.activeFocus ? "#343640" : "#24262e"
                border.color: soft.primary || soft.selected || soft.activeFocus ? win.accent : win.rule
                border.width: 1
                opacity: soft.enabled ? 1 : .45
            }
            contentItem: Txt {
                id: caption
                width:soft.width
                text:soft.text; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
                font.weight:soft.selected || soft.primary ? Font.DemiBold : Font.Normal
                opacity:soft.enabled ? 1 : .55
            }
        }
        component GroupCard: Column {
            spacing: 0
            width: parent.width
        }
        component Separator: Rectangle { width: parent.width; height: 1; color: win.rule; visible: parent.visible }
        component SettingRow: Item {
            id: setting
            property string caption
            property string description
            default property alias control: right.data
            readonly property bool stacked: width < 325
            width: parent.width
            height: Math.max(59, labels.implicitHeight+21+(stacked ? right.implicitHeight+8 : 0))
            Column {
                id:labels
                width:setting.stacked ? parent.width : Math.max(110,parent.width-right.implicitWidth-16)
                anchors.left:parent.left
                y:setting.stacked ? 8 : (parent.height-height)/2
                spacing:3
                Txt { width:parent.width; text:setting.caption; wrapMode:Text.Wrap; font.weight:Font.DemiBold }
                Txt { width:parent.width; text:setting.description; wrapMode:Text.Wrap; color:win.muted; font.pixelSize:12; visible:!!text }
            }
            Row {
                id:right
                anchors.right:parent.right
                y:setting.stacked ? labels.y+labels.height+7 : (parent.height-height)/2
                spacing:6
            }
        }
        component Toggle: QQC.AbstractButton {
            id:toggle
            implicitWidth:43; implicitHeight:25; hoverEnabled:true
            Accessible.role: Accessible.CheckBox
            Accessible.checkable: true
            Accessible.checked: checked
            checkable:false
            background: Rectangle {
                radius:13; border.color:toggle.activeFocus ? win.accent : win.rule
                border.width:1; color:toggle.checked ? Qt.tint("#505766",Qt.rgba(win.accent.r,win.accent.g,win.accent.b,.25)) : "#323440"
                Rectangle {
                    anchors.verticalCenter:parent.verticalCenter
                    width:17; height:17; radius:9; x:toggle.checked ? parent.width-width-4 : 4
                    color:toggle.checked ? "#f8f8fc" : "#b9bdc9"
                    Behavior on x { NumberAnimation { duration:win.values.motion==="reduced" ? 0 : 100 } }
                }
            }
        }
        component Picker: QQC.ComboBox {
            id: pick
            property string chosen: ""
            textRole: "label"; valueRole: "value"
            currentIndex: model ? model.findIndex(o=>String(o.value)===chosen) : -1
            implicitWidth: 143; implicitHeight: 34
            hoverEnabled: true
            font.family: win.typeface; font.pixelSize:12
            contentItem: Txt {
                text: pick.displayText
                leftPadding: 9; rightPadding:25; elide:Text.ElideRight; font.pixelSize:12
                color: pick.enabled ? win.ink : win.muted
            }
            indicator: Txt { x:pick.width-22; height:pick.height; text:"⌄"; color:win.muted }
            background: Rectangle { radius:8; color:pick.hovered ? "#343640" : "#24262e"; border.color:pick.activeFocus ? win.accent : win.rule }
            delegate: QQC.ItemDelegate {
                required property var modelData
                required property int index
                width: pick.width; height: 34
                highlighted: pick.highlightedIndex === index
                contentItem: Txt { text:modelData.label; elide:Text.ElideRight }
                background: Rectangle { radius:7; color: parent.highlighted ? "#3d3f4b" : "transparent" }
            }
            popup: QQC.Popup {
                y: pick.height+3; width:pick.width; padding:4
                implicitHeight: Math.min(194,list.contentHeight+8)
                background: Rectangle { radius:10; color:"#22232b"; border.color:win.rule }
                contentItem: ListView { id:list; clip:true; model:pick.popup.visible ? pick.delegateModel : null; currentIndex:pick.highlightedIndex; boundsBehavior:Flickable.StopAtBounds }
            }
        }
        component PrefKeys: Picker {
            property string field
            chosen: String(win.values[field] || "")
            enabled: !win.saving
            onActivated: index => { if (index >= 0) win.change(field, String(model[index].value)); }
        }
        component Link: SoftButton {
            text:"Открыть ›"
            property string targetPage
            onClicked:win.openSection(targetPage)
        }

        GridLayout {
            anchors.fill: parent; anchors.margins: 12
            columns: body.compact ? 1 : 2
            columnSpacing: 0; rowSpacing: 9
            Rectangle {
                id:sidebar
                Layout.fillWidth:body.compact; Layout.fillHeight:!body.compact
                Layout.preferredWidth:body.compact ? -1 : 185
                Layout.preferredHeight:body.compact ? 91 : -1
                color:"#20222a"; radius:13; border.color:win.rule
                Column {
                    anchors { left:parent.left; right:parent.right; top:parent.top; margins:8 }
                    spacing:8
                    Row {
                        visible:!body.compact; height:51
                        spacing:9; leftPadding:7
                        Rectangle {
                            width:33;height:33;radius:8;anchors.verticalCenter:parent.verticalCenter
                            color:"#33343f"; border.color:win.rule
                            Image { anchors.centerIn:parent; width:17;height:19; source:Qt.resolvedUrl("icons/vesper-mark.svg");fillMode:Image.PreserveAspectFit }
                        }
                        Column {
                            spacing:1; anchors.verticalCenter:parent.verticalCenter
                            Txt { text:"Vesper"; font.pixelSize:18; font.weight:Font.DemiBold }
                            Txt { text:"Настройки"; color:win.muted; font.pixelSize:11 }
                        }
                    }
                    Grid {
                        width:parent.width
                        columns:body.compact ? 3 : 1
                        spacing:4
                        Repeater {
                            model:win.pages
                            QQC.AbstractButton {
                                id:nav
                                required property int index
                                required property var modelData
                                width: body.compact ? (sidebar.width-24)/3 : sidebar.width-16
                                height:body.compact ? 33 : 37
                                hoverEnabled:true
                                Accessible.name:modelData.name
                                background: Rectangle {
                                    radius:8
                                    color:nav.index===win.page ? "#343542" : nav.hovered || nav.activeFocus ? "#2d303a" : "transparent"
                                    Rectangle { visible:nav.index===win.page; x:3; width:2;height:14;radius:1;anchors.verticalCenter:parent.verticalCenter;color:win.accent }
                                }
                                contentItem:Item {
                                    Image { x:body.compact ? 7 : 12; anchors.verticalCenter:parent.verticalCenter; width:15; height:15; source:Marks.icon(nav.modelData.icon); layer.enabled:true; layer.effect:MultiEffect { colorization:1; colorizationColor:"#f4f3ef" } opacity:nav.index===win.page ? .97 : .67 }
                                    Txt { x:body.compact ? 27 : 36; width:parent.width-x-5; height:parent.height; text:nav.modelData.name; elide:Text.ElideRight; font.pixelSize:body.compact ? 12 : 13; font.weight:nav.index===win.page ? Font.DemiBold : Font.Normal }
                                }
                                onClicked:win.pageRequested(index)
                            }
                        }
                    }
                }
                Txt {
                    visible:!body.compact
                    anchors { left:parent.left; right:parent.right; bottom:parent.bottom; margins:14 }
                    text:win.osName; Accessible.name:win.osPrettyName
                    elide:Text.ElideRight; color:win.muted; font.pixelSize:11
                }
            }
            Item {
                Layout.fillWidth:true; Layout.fillHeight:true
                readonly property int inset:body.compact ? 10 : 24
                Column {
                    id:heading
                    x:parent.inset; y:body.compact ? 8 : 16
                    width:parent.width-x-53; spacing:2
                    Txt { width:parent.width; text:win.pages[win.page].name; elide:Text.ElideRight; font.pixelSize:body.compact ? 22 : 27; font.weight:Font.DemiBold }
                    Txt { width:parent.width; text:win.pages[win.page].lead; elide:Text.ElideRight; color:win.muted; font.pixelSize:12 }
                    DragHandler { target:null; onActiveChanged:if (active) win.startSystemMove() }
                }
                SoftButton {
                    text:"×"; Accessible.name:"Закрыть настройки"
                    width:32; height:32; pad:8
                    anchors { top:parent.top; right:parent.right; topMargin:12; rightMargin:10 }
                    onClicked:win.dismissed()
                }
                Rectangle { anchors { left:heading.left; right:parent.right; rightMargin:10; top:heading.bottom; topMargin:11 }
                    height:1; color:win.rule }
                Flickable {
                    id:view
                    anchors { left:parent.left; leftMargin:parent.inset; right:parent.right; rightMargin:10; top:heading.bottom; topMargin:20; bottom:parent.bottom; bottomMargin:notice.visible ? 32 : 4 }
                    contentWidth:width; contentHeight:pane.implicitHeight; clip:true
                    boundsBehavior:Flickable.StopAtBounds
                    QQC.ScrollBar.vertical:QQC.ScrollBar { policy:QQC.ScrollBar.AsNeeded; width:6 }
                    Loader {
                        id:pane
                        width:view.width-8
                        sourceComponent:[appearance,windows,keys,screenPage,connections,powerPage][win.page]
                    }
                }
                Txt {
                    id:notice
                    anchors { left:heading.left; right:parent.right; bottom:parent.bottom; rightMargin:10 }
                    height:25; visible:!!win.saveError || win.saving
                    text:win.saveError || "Применяю…"; color:win.saveError ? "#ffb8ad" : win.muted
                    elide:Text.ElideRight; font.pixelSize:12
                }
            }
        }
        Component {
            id:appearance
            GroupCard {
                SettingRow { caption:"Обои"; description:"Выбрать изображение. Акцент Vesper подстроится под него."; Link { targetPage:"wallpaper" } }
                Separator {}
                SettingRow {
                    caption:"Показывать док постоянно"; description:"В полноэкранных приложениях док всё равно скрывается."
                    Toggle { Accessible.name: "Показывать док постоянно"; checked:win.values.dock==="always"; enabled:!win.saving; onClicked:win.change("dock",win.values.dock==="always" ? "auto" : "always") }
                }
                Separator {}
                SettingRow {
                    caption:"Анимации"; description:"Когда выключены, окна и меню открываются без переходов."
                    Toggle { Accessible.name: "Анимации"; checked:win.values.motion==="full"; enabled:!win.saving; onClicked:win.change("motion",win.values.motion==="full" ? "reduced" : "full") }
                }
                Separator {}
                SettingRow {
                    caption:"Параметры по умолчанию"; description:"Только настройки Vesper. Обои, ярлыки и масштаб экранов не сбрасываются."
                    SoftButton { text:win.resetArmed ? "Подтвердить" : "Сбросить…"; enabled:!win.saving; onClicked:if (win.resetArmed) {win.resetArmed=false;win.resetPreferences();} else {win.resetArmed=true;resetDeadline.restart();} }
                }
            }
        }
        Timer { id:resetDeadline; interval:4500; onTriggered:win.resetArmed=false }
        Component {
            id:windows
            GroupCard {
                SettingRow {
                    caption:"Новые окна"; description:"Применяется к новым окнам. SUPER + V переключает уже открытое."
                    PrefKeys { field:"windows"; Accessible.name:"Режим новых окон"; model:[{label:"Тайлинг",value:"tiled"},{label:"Плавающие",value:"floating"}] }
                }
                Separator {}
                SettingRow {
                    caption:"Естественная прокрутка"; description:"Меняет направление прокрутки тачпада, не мыши."
                    Toggle { Accessible.name:"Естественная прокрутка"; checked:win.values.scroll==="natural";enabled:!win.saving;onClicked:win.change("scroll",win.values.scroll==="natural" ? "traditional" : "natural") }
                }
                Separator {}
                SettingRow {
                    caption:"Поиск жестом"; description:"Три пальца вверх открывают поиск, вниз закрывают. Горизонтальные жесты остаются."
                    Toggle { Accessible.name:"Поиск жестом"; checked:win.values.gestures==="on";enabled:!win.saving;onClicked:win.change("gestures",win.values.gestures==="on" ? "off" : "on") }
                }
            }
        }
        Component {
            id:keys
            GroupCard {
                SettingRow {
                    caption:"Открыть терминал"; description:"Сочетание запуска Kitty."
                    PrefKeys { field:"terminal"; Accessible.name:"Сочетание для терминала"; model:[{label:"SUPER + Enter",value:"Return"},{label:"SUPER + T",value:"T"},{label:"SUPER + F2",value:"F2"}] }
                }
                Separator {}
                SettingRow {
                    caption:"Закрыть окно"; description:"Закрывает окно, которое сейчас в фокусе."
                    PrefKeys { field:"close"; Accessible.name:"Сочетание для закрытия окна"; model:[{label:"SUPER + Q",value:"Q"},{label:"SUPER + F4",value:"F4"},{label:"SUPER + Backspace",value:"BackSpace"}] }
                }
                Separator {}
                SettingRow {
                    caption:"Открыть поиск"; description:"Одиночное нажатие SUPER продолжит открывать поиск."
                    PrefKeys { field:"search"; Accessible.name:"Сочетание для поиска"; model:[{label:"SUPER + Space",value:"space"},{label:"SUPER + D",value:"D"},{label:"SUPER + F3",value:"F3"}] }
                }
                Separator {}
                SettingRow { caption:"Все сочетания"; description:"Включая Alt+Tab, жесты и скриншоты. SUPER + /."; Link { targetPage:"shortcuts" } }
            }
        }
        Component {
            id:screenPage
            GroupCard {
                SettingRow {
                    caption:"Дисплей"; description:win.monitor ? String(win.monitor.width)+" × "+String(win.monitor.height)+" · "+Math.round(win.monitor.refreshRate)+" Гц" : "Читаю список подключённых дисплеев…"
                    Picker { chosen:win.selectedDisplay; Accessible.name:"Дисплей"; enabled:!win.pending && !!win.displays.length; model:win.displays.map(d=>({label:d.name,value:d.name})); onActivated:index=>win.selectedDisplay=String(model[index].value) }
                }
                Separator {}
                SettingRow {
                    caption:"Масштаб интерфейса"; description:win.monitor?.restricted ? "Масштаб недоступен для этого режима дисплея." : win.monitor ? "Сейчас "+Math.round(win.monitor.scale*100)+"%. Разрешение не меняется." : "Недоступно без подключённого дисплея."
                    Picker {
                        id: scalePicker
                        chosen:String(win.monitor?.savedScale ?? "auto")
                        Accessible.name:"Масштаб интерфейса"
                        enabled:!!win.monitor && !win.monitor.restricted && ((win.monitor.choices || []).length>0 || win.monitor.canReset) && !displayRun.running && !win.pending
                        model:[{label:"Авто",value:"auto"}].concat((win.monitor?.choices || []).map(x=>({label:String(Math.round(x*100))+" %",value:String(x)})))
                        onActivated:index=>{ if (index<0 || !win.monitor) return; const value=String(model[index].value); if (value !== String(win.monitor.savedScale) && (value!=="auto" || win.monitor.canReset)) win.showDisplay("preview",[win.monitor.name,value]); }
                    }
                }
                Rectangle {
                    visible:!!win.pending; width:parent.width; height:visible ? 90 : 0; radius:10
                    color:"#323642";border.color:win.accent
                    Txt { x:10;y:7;width:parent.width-20;height:30;text:"Сохранить масштаб? Откат через "+win.secondsLeft+" с."; wrapMode:Text.Wrap; font.weight:Font.DemiBold }
                    Row {
                        anchors { right:parent.right; bottom:parent.bottom; margins:10 }
                        spacing:6
                        SoftButton { text:"Отменить"; enabled:!displayRun.running; onClicked:win.showDisplay("revert",[win.pending.token]) }
                        SoftButton { text:"Сохранить"; primary:true; enabled:!displayRun.running && win.secondsLeft>0; onClicked:win.showDisplay("confirm",[win.pending.token]) }
                    }
                }
                Txt { visible:!!win.displayError; width:parent.width; text:win.displayError; color:"#ffb8ad";wrapMode:Text.Wrap }
                Separator {}
                SettingRow { caption:"Яркость"; description:"Открыть ползунок в Пункте управления."; Link { targetPage:"controls" } }
            }
        }
        Component {
            id:connections
            GroupCard {
                SettingRow { caption:"Wi-Fi"; description:"Сети, пароли и автоподключение."; Link { targetPage:"wifi" } }
                Separator {}
                SettingRow { caption:"Bluetooth"; description:"Поиск, подключение и сохранённые устройства."; Link { targetPage:"bluetooth" } }
                Separator {}
                SettingRow { caption:"Вывод звука"; description:"Динамики, наушники и другие устройства."; Link { targetPage:"outputs" } }
                Separator {}
                SettingRow { caption:"Уведомления"; description:"История уведомлений Vesper."; Link { targetPage:"notifications" } }
                Separator {}
                SettingRow { caption:"Режим полёта"; description:"Переключатели связи в Пункте управления."; Link { targetPage:"controls" } }
            }
        }
        Component {
            id:powerPage
            GroupCard {
                SettingRow {
                    caption:win.battery >= 0 ? "Батарея · "+win.battery+"%" : "Батарея"
                    description:win.battery >= 0 ? (win.charging ? "Подключено питание." : "Работа от батареи.") : "Нет данных о батарее."
                }
                Separator {}
                SettingRow { caption:"Заблокировать"; description:"Оставить программы открытыми."; SoftButton { text:"Блокировать"; onClicked:win.power("lock") } }
                Separator {}
                SettingRow { caption:"Режим сна"; description:"Приостановить работу до пробуждения."; SoftButton { text:"Режим сна…"; onClicked:win.power("suspend") } }
                Separator {}
                SettingRow { caption:"Перезапуск и выключение"; description:"Система попросит подтвердить действие."; SoftButton { text:"Перезапуск…"; onClicked:win.power("reboot") }
                    SoftButton { text:"Выключить…"; onClicked:win.power("poweroff") } }
            }
        }
    }
}

