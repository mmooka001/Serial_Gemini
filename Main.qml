import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import MySerial_Gemini
import com.gemini.serial
import QtQuick.Dialogs
import QtCore

Window {
    id: window
    width: windowState.normalGeometry.width
    height: windowState.normalGeometry.height
    minimumWidth: 700
    minimumHeight: 550
    visible: false

    // 窗口过窄时自动收起右侧功能面板与连接配置抽屉，避免中间区被压缩、面板被挤出屏幕。
    // layoutReady 防止初始化阶段 width 从 0 增长时误触发
    property bool layoutReady: false
    onWidthChanged: {
        if (layoutReady) narrowLayoutTimer.restart()
    }
    Timer {
        id: narrowLayoutTimer
        interval: 100
        onTriggered: {
            if (windowState.restoring || window.visibility === Window.Minimized) return
            if (window.sidePanel >= 0 && window.width < 780) window.sidePanel = -1
        }
    }
    title: qsTr("MySerial Gemini")
    color: "transparent"
    property bool stayOnTop: settingsStore.uiPreference("stayOnTop", false)
    onStayOnTopChanged: if (layoutReady) settingsStore.setUiPreference("stayOnTop", stayOnTop)
    flags: Qt.Window | Qt.FramelessWindowHint | (stayOnTop ? Qt.WindowStaysOnTopHint : 0)

    readonly property bool isNarrow: width < 1100
    readonly property bool isUltraNarrow: width < 900
    readonly property bool edgeToEdge: visibility === Window.Maximized || visibility === Window.FullScreen

    WindowStateController {
        id: windowState
        targetWindow: window
        onRestoringChanged: if (!restoring && window.layoutReady) narrowLayoutTimer.restart()
        normalGeometry: settingsStore.restoredWindowGeometry()
        preferredVisibility: settingsStore.uiPreference("windowVisibility", Window.Windowed)
        onNormalGeometryChanged: if (window.layoutReady) settingsStore.setUiPreference("windowGeometry", normalGeometry)
        onPreferredVisibilityChanged: if (window.layoutReady) settingsStore.setUiPreference("windowVisibility", preferredVisibility)
    }
    property bool discardCommandEditsOnClose: false
    onClosing: (event) => {
        windowState.rememberGeometry()
        if (discardCommandEditsOnClose) return
        flushCommandEdits()
        if (!commandStore.saveCurrent()) {
            event.accepted = false
            commandDiscardDialog.closingWindow = true
            commandDiscardDialog.open()
        }
    }

    readonly property bool useNativeAcrylic: acrylic.available === true
    readonly property var lineEndings: ["无", "LF", "CR", "CRLF"]
    property int contentTextSize: Math.max(8, Math.min(32, settingsStore.uiPreference("contentTextSize", 14)))
    property int interfaceTextSize: Math.max(10, Math.min(20, settingsStore.uiPreference("interfaceTextSize", 14)))
    property int receivePacketMode: settingsStore.uiPreference("receivePacketMode", 0)
    property int receivePacketMs: settingsStore.uiPreference("receivePacketMs", 20)
    property int receivePacketBytes: settingsStore.uiPreference("receivePacketBytes", 64)
    readonly property int minimumLoopInterval: 1
    readonly property int maximumLoopInterval: 3600000

    function updateReceivePackets() {
        serialManager.configureReceivePackets(receivePacketMode, receivePacketMs, receivePacketBytes)
        settingsStore.setUiPreference("receivePacketMode", receivePacketMode)
        settingsStore.setUiPreference("receivePacketMs", receivePacketMs)
        settingsStore.setUiPreference("receivePacketBytes", receivePacketBytes)
    }
    onReceivePacketModeChanged: if (layoutReady) updateReceivePackets()
    onReceivePacketMsChanged: if (layoutReady) updateReceivePackets()
    onReceivePacketBytesChanged: if (layoutReady) updateReceivePackets()
    onContentTextSizeChanged: if (layoutReady) settingsStore.setUiPreference("contentTextSize", contentTextSize)
    onInterfaceTextSizeChanged: if (layoutReady) settingsStore.setUiPreference("interfaceTextSize", interfaceTextSize)

    function countSelectedBytes(editor, currentEncoding) {
        if (!editor || !editor.countsBytes || !editor.selectedText.length) return 0
        if (!editor.countsHexBytes)
            return serialManager.encodedByteCount(editor.selectedByteText ?? editor.selectedText,
                                                  editor.byteEncoding || currentEncoding)
        if (editor.spacedHexBytes) {
            const start = editor.selectionStart
            const end = editor.selectionEnd
            const count = Math.ceil(end / 3) - Math.floor(start / 3)
            return Math.max(0, count - (start % 3 === 2 ? 1 : 0))
        }
        return serialManager.prepareHexInput(editor.selectedText, false).byteCount
    }
    readonly property int selectedBytes: countSelectedBytes(activeFocusItem, settingsStore.dataEncoding)
    readonly property bool hasByteSelection: activeFocusItem && activeFocusItem.countsBytes === true
                                              && activeFocusItem.selectedText.length > 0

    function clearTerminal() {
        if (hasByteSelection) activeFocusItem.deselect()
        serialManager.discardReceivePacket()
        pendingTerminalRows.length = 0
        terminalModel.clear()
        recordStore.clearRecords()
    }

    property var pendingTerminalRows: []
    function appendTerminalRow(ascii, hex, sent, hexMode, timestampMs, encoding) {
        pendingTerminalRows.push({
            contentAscii: ascii, contentHex: hex, isHexMode: hexMode,
            byteCount: Math.floor((hex.length + 1) / 3),
            isSent: sent, encoding: encoding,
            timestamp: Qt.formatDateTime(new Date(timestampMs > 0 ? timestampMs : Date.now()), "hh:mm:ss.zzz")
        })
        if (!terminalBatchTimer.running) terminalBatchTimer.start()
    }
    Timer {
        id: terminalBatchTimer
        interval: 33
        onTriggered: {
            // Keep the newest rows when a burst exceeds the terminal's display history.
            if (window.pendingTerminalRows.length > 10000)
                window.pendingTerminalRows.splice(0, window.pendingTerminalRows.length - 10000)
            const rows = window.pendingTerminalRows.splice(0, 256)
            if (!rows.length) return
            const removeCount = Math.max(0, terminalModel.count + rows.length - 10000)
            if (removeCount) terminalModel.remove(0, removeCount)
            terminalModel.append(rows)
            if (window.autoScroll && window.sidePanel !== 4) Qt.callLater(window.followTerminal)
            if (window.pendingTerminalRows.length) terminalBatchTimer.restart()
        }
    }

    property int themeMode: settingsStore.themeMode
    readonly property bool isDark: appTheme.dark

    // 磨砂层染色随主题切换（深色=暗 tint，浅色=白 tint）
    function updateAcrylicTint() {
        var tint = isDark ? appTheme.workspace : appTheme.surface
        acrylic.setTint(tint.r, tint.g, tint.b, isDark ? 0.55 : 0.65)
    }
    onIsDarkChanged: if (layoutReady) Qt.callLater(updateAcrylicTint)

    AppTheme {
        id: appTheme
        popupBackdrop: rootRect
        popupMotion: settingsStore.uiPreference("popupMotion", true)
        onPopupMotionChanged: settingsStore.setUiPreference("popupMotion", popupMotion)
        uiFontScale: window.interfaceTextSize / 14
        mode: window.themeMode
        style: settingsStore.colorStyle
        appearance: settingsStore.appearanceMode
        customAccent: settingsStore.customAccent
        customAccentEnabled: settingsStore.useCustomAccent
    }
    AppTheme {
        id: commandTheme
        popupBackdrop: rootRect
        popupMotion: appTheme.popupMotion
        uiFontScale: appTheme.uiFontScale * 15 / 14
        mode: appTheme.mode
        style: appTheme.style
        appearance: appTheme.appearance
        systemDark: appTheme.systemDark
        customAccent: appTheme.customAccent
        customAccentEnabled: appTheme.customAccentEnabled
    }
    Connections {
        target: appTheme
        function onSurfaceChanged() { if (layoutReady) Qt.callLater(updateAcrylicTint) }
        function onWorkspaceChanged() { if (layoutReady) Qt.callLater(updateAcrylicTint) }
    }
    readonly property var themeNames: appTheme.names
    readonly property color clCard: appTheme.surface
    readonly property color clInput: appTheme.block
    readonly property color clHeader: appTheme.alpha(appTheme.raised, 0.35)
    readonly property color clText: appTheme.secondary
    readonly property color clHighlight: appTheme.primary
    readonly property color clBorder: appTheme.line
    readonly property color whiteText: appTheme.text
    readonly property color grayPlaceholder: appTheme.muted
    readonly property color clWorkspace: appTheme.workspace
    readonly property color clToolSurface: appTheme.surface
    readonly property color clCanvas: appTheme.surface
    readonly property color clSurfaceLine: appTheme.line
    // 左侧面板统一状态：-1=全关 0=连接 1=指令 2=码表 3=设置 4=比对（互斥）
    property int sidePanel: settingsStore.uiPreference("sidePanel", 0)
    onSidePanelChanged: if (layoutReady) settingsStore.setUiPreference("sidePanel", sidePanel)
    property int sidePanelWidth: settingsStore.sidePanelWidth
    readonly property bool sidePanelDragActive: sidebarResize.active
    property int clickOffset: 0           // Click animation offset

    // Layout constants
    readonly property int panelGap: 12
    readonly property int moduleRadius: 14
    readonly property int leftRailWidth: 56
    readonly property int minimumCenterWidth: 200

    // Clamp panels so center never collapses
    readonly property int maxSidePanelWidth: Math.max(200, bodyBg.width - panelGap * 3 - minimumCenterWidth)
    readonly property int collapsePanelWidth: 180
    readonly property int effectiveSidePanelWidth: Math.max(collapsePanelWidth, Math.min(sidePanelWidth, maxSidePanelWidth))
    SidebarResizeController {
        id: sidebarResize
        minimumWidth: collapsePanelWidth
        maximumWidth: maxSidePanelWidth
        property int savedPanel: 0
        property int savedWidth: 0
        onWidthRequested: (width) => sidePanelWidth = width
        onCollapsedChanged: {
            if (active) sidePanel = collapsed ? -1 : savedPanel
        }
    }
    property int sendPanelHeight: settingsStore.uiPreference("sendPanelHeight", 180)
    onSendPanelHeightChanged: if (layoutReady) settingsStore.setUiPreference("sendPanelHeight", sendPanelHeight)
    readonly property int minSendPanelHeight: 160
    readonly property int minTerminalHeight: 160
    readonly property int terminalSendGap: 15
    readonly property int maxSendPanelHeight: Math.max(minSendPanelHeight, centerColumn.height - minTerminalHeight - terminalSendGap)

    // 阈值包含控件实际宽度、左右内边距和行间距，避免窄窗口把控件裁成半截。
    readonly property real toolbarSizeFactor: Math.max(1, appTheme.uiFontScale)
    readonly property bool showChecksumControl: sendCard.width >= 588 * toolbarSizeFactor
    readonly property bool showAutoControl: sendCard.width >= 488 * toolbarSizeFactor || autoSending
    readonly property bool showTimeControl: sendCard.width >= (autoSending ? 487 : 423) * toolbarSizeFactor
    readonly property bool showTxModeControl: sendCard.width >= (autoSending ? 374 : 310) * toolbarSizeFactor
    readonly property bool showRxModeControl: sendCard.width >= (autoSending ? 264 : 200) * toolbarSizeFactor
    property bool globalRxHex: settingsStore.uiPreference("rxHex", true)
    onGlobalRxHexChanged: if (layoutReady) settingsStore.setUiPreference("rxHex", globalRxHex)
    property alias globalTxHex: inputSender.hexMode
    onGlobalTxHexChanged: if (layoutReady) settingsStore.setUiPreference("txHex", globalTxHex)
    readonly property int savedTxMode: settingsStore.uiPreference("txMode", settingsStore.uiPreference("txHex", true) ? 1 : 0)
    property bool globalTimestamp: settingsStore.uiPreference("timestamp", true)
    onGlobalTimestampChanged: if (layoutReady) settingsStore.setUiPreference("timestamp", globalTimestamp)
    property int currentPageIndex: settingsStore.uiPreference("page", 0)
    onCurrentPageIndexChanged: if (layoutReady) settingsStore.setUiPreference("page", currentPageIndex)
    property bool autoScroll: settingsStore.uiPreference("autoScroll", true)
    onAutoScrollChanged: if (layoutReady) settingsStore.setUiPreference("autoScroll", autoScroll)
    readonly property string checksumValue: checksumCombo.currentIndex > 0 && !inputSender.previewPending
        ? (inputSender.joinMode ? inputSender.inputPreview.checksum
           : ChecksumHelper.hexChecksumPreview(sendInput.text, globalTxHex, checksumCombo.currentIndex, settingsStore.dataEncoding))
        : ""

    function exportTimestamp() {
        return Qt.formatDateTime(new Date(), "yyyyMMddhhmmss")
    }

    function commandExportFileName() {
        return "指令 " + exportTimestamp() + ".json"
    }

    function recordExportFileName() {
        return "对话记录 " + exportTimestamp() + ".csv"
    }

    function fileUrlFromLocalPath(path) {
        var normalized = String(path).replace(/\\/g, "/")
        if (normalized.indexOf("file:/") === 0)
            return normalized
        if (normalized.charAt(0) === "/")
            return "file://" + normalized
        return "file:///" + normalized
    }

    function defaultExportFileUrl(fileName) {
        return fileUrlFromLocalPath(StandardPaths.writableLocation(StandardPaths.DocumentsLocation) + "/" + fileName)
    }

    // Send history
    property var sendHistory: []
    property int historyIndex: -1  // -1 = current input, 0+ = history position

    readonly property bool autoSending: inputSender.running
    property alias sendInterval: inputSender.interval

    // 指令循环持有自己的队列、间隔和运行状态。
    property var loopCmds: []
    property int loopIndex: -1
    property bool loopSending: false
    property int loopInterval: settingsStore.uiPreference("loopInterval", 500)
    onLoopIntervalChanged: if (layoutReady) settingsStore.setUiPreference("loopInterval", loopInterval)
    onSendIntervalChanged: if (layoutReady) settingsStore.setUiPreference("sendInterval", sendInterval)
    property var portList: []

    function refreshPorts() {
        var preferredPort = settingsStore.uiPreference("portName", "")
        portList = serialManager.availablePorts()
        for (var i = 0; i < portList.length; ++i) {
            if (portList[i].name === preferredPort) { portCombo.currentIndex = i; break }
        }
    }

    SendController {
        id: inputSender
        backend: serialManager
        hexMode: window.savedTxMode === 1
        joinMode: window.savedTxMode === 2
        onModeChanged: if (window.layoutReady) settingsStore.setUiPreference("txMode", mode)
        interval: settingsStore.uiPreference("sendInterval", 500)
        inputText: sendInput.text
        checksumType: checksumCombo.currentIndex
    }

    Timer {
        id: startupPortRefreshTimer
        interval: 200
        repeat: false
        onTriggered: refreshPorts()
    }

    Timer {
        id: loopTimer
        interval: loopInterval
        repeat: false
        onTriggered: {
            if (!loopSending || loopCmds.length === 0) {
                loopSending = false
                loopIndex = -1
                return
            }
            var cmd = loopCmds[loopIndex]
            if (!window.sendCommand(cmd.payload, cmd.isHex)) {
                loopSending = false
                loopIndex = -1
                return
            }
            loopIndex++
            if (loopIndex >= loopCmds.length) loopIndex = 0  // loop forever
            if (loopSending) loopTimer.start()
        }
    }

    function startLoopSend() {
        if (loopSending) return
        if (!serialManager.isOpen) { inputSender.notice = "请先连接串口。"; return }
        var cmds = []
        for (var gIdx = 0; gIdx < commandStore.groups.length; ++gIdx) {
            var commands = commandStore.groups[gIdx].commands || []
            for (var cIdx = 0; cIdx < commands.length; ++cIdx) {
                if (checkedMap[gIdx + ":" + cIdx] === true) {
                    var cmd = commands[cIdx]
                    cmds.push({ payload: cmd.payload, isHex: cmd.isHex || false })
                }
            }
        }
        if (cmds.length === 0) { inputSender.notice = "请先勾选要循环发送的指令。"; return }
        inputSender.notice = ""
        loopCmds = cmds
        loopIndex = 0
        loopSending = true
        loopTimer.start()
    }

    property string deleteType: ""
    property int targetGroupIdx: -1
    property int targetCmdIdx: -1
    property var checkedMap: ({})
    property var foldedGroups: ({})
    property bool groupsCollapsedForReorder: false
    property real groupDragScrollY: 0
    property int groupDropIndex: -1

    function flushCommandEdits() {
        for (var i = 0; i < cmdListView.count; ++i) {
            var group = cmdListView.itemAtIndex(i)
            if (group) group.flushEdits()
        }
    }

    function prepareCommandLibraryChange() {
        commandReorder.cancel()
        flushCommandEdits()
        loopSending = false
        loopTimer.stop()
        loopIndex = -1
        loopCmds = []
    }

    function refreshCommandFiles() {
        prepareCommandLibraryChange()
        if (!commandStore.saveCurrent()) {
            commandDiscardDialog.closingWindow = false
            commandDiscardDialog.open()
            return
        }
        commandStore.refreshFiles()
    }

    Connections {
        target: commandStore
        function onLibraryReloaded() {
            loopSending = false
            loopTimer.stop()
            loopIndex = -1
            loopCmds = []
            checkedMap = ({})
            foldedGroups = ({})
            cmdSearchField.clear()
            deleteConfirmOverlay.visible = false
            Qt.callLater(() => cmdListView.positionViewAtBeginning())
        }
    }

    CommandReorderController {
        id: commandReorder
        surface: rootRect
        view: cmdListView
        onGroupDragEnded: {
            groupsCollapsedForReorder = false
            Qt.callLater(() => {
                cmdListView.forceLayout()
                if (groupDropIndex >= 0) {
                    cmdListView.currentIndex = groupDropIndex
                    cmdListView.positionViewAtIndex(groupDropIndex, ListView.Contain)
                } else {
                    cmdListView.contentY = Math.max(cmdListView.originY,
                        Math.min(groupDragScrollY, cmdListView.originY + Math.max(0, cmdListView.contentHeight - cmdListView.height)))
                }
                groupDropIndex = -1
            })
        }
        onMoveRequested: (group, from, to, name, payload) => {
            var selection = group < 0 ? remapGroups(checkedMap, from, to, true) : remapSelection(checkedMap, group, from, to)
            var scrollY = cmdListView.contentY
            if (group < 0) {
                groupDropIndex = to
                foldedGroups = remapGroups(foldedGroups, from, to, false)
            }
            var moved = group < 0 ? commandStore.moveGroup(from, to, name)
                                  : commandStore.moveCommand(group, from, to, {name: name, payload: payload})
            if (moved) {
                checkedMap = selection
                if (group >= 0) Qt.callLater(() => {
                    cmdListView.forceLayout()
                    cmdListView.contentY = Math.max(cmdListView.originY, Math.min(scrollY, cmdListView.originY + Math.max(0, cmdListView.contentHeight - cmdListView.height)))
                })
            } else if (group < 0) groupDropIndex = -1
        }
    }

    function sendCommand(payload, isHex) {
        return inputSender.sendPreset(payload, isHex)
    }

    function doSend() {
        if (!inputSender.sendOnce()) return
        // Record to history
        var h = sendHistory.slice()
        h.unshift(sendInput.text)
        if (h.length > 50) h.pop()
        sendHistory = h
        historyIndex = -1

    }

    function navigateHistory(direction) {
        if (sendHistory.length === 0) return
        if (direction === "up") {
            if (historyIndex < sendHistory.length - 1) {
                historyIndex++
            }
        } else {
            if (historyIndex > 0) {
                historyIndex--
            } else if (historyIndex === 0) {
                historyIndex = -1
            }
        }
        if (historyIndex === -1) {
            sendInput.text = ""
        } else {
            sendInput.text = sendHistory[historyIndex]
        }
    }

    component SidePanelHeading: Text {
        Layout.preferredHeight: Math.max(32, implicitHeight + 8)
        verticalAlignment: Text.AlignVCenter
        color: window.whiteText
        font.bold: true
        font.pixelSize: appTheme.uiPixels(15)
    }

    component UiButton: ActionButton {
        theme: appTheme
    }

    component ModeSwitch: SegmentedControl {
        theme: appTheme
    }

    component IntervalControl: IntervalField {
        theme: appTheme
        minimum: window.minimumLoopInterval
        maximum: window.maximumLoopInterval
    }

    component ConfigComboBox: GlassComboBox {
        uiFontScale: appTheme.uiFontScale
        backdropItem: rootRect
        popupMotion: appTheme.popupMotion
        dark: window.isDark
        textColor: window.whiteText
        secondaryTextColor: window.clText
        inputColor: window.clInput
        surfaceColor: appTheme.raised
        outlineColor: window.clBorder
        accentColor: window.clHighlight
    }

    component CompareInput: ScrollView {
        id: pane
        required property string editorName
        required property string placeholder
        readonly property alias text: editor.text
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: 1
        clip: true
        contentWidth: availableWidth
        rightPadding: comparisonScrollBar.width + 2
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        ScrollBar.vertical: SlimScrollBar {
            id: comparisonScrollBar
            objectName: pane.editorName + "ScrollBar"
            parent: pane
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            theme: appTheme
            policy: ScrollBar.AlwaysOn
            interactive: true
            opacity: 1
        }
        background: Rectangle {
            radius: 10
            color: appTheme.block
            border.color: editor.activeFocus ? appTheme.primary : appTheme.line
        }
        TextArea {
            id: editor
            objectName: pane.editorName
            readonly property bool countsBytes: true
            readonly property bool countsHexBytes: false
            placeholderText: pane.placeholder
            placeholderTextColor: appTheme.muted
            textFormat: TextEdit.PlainText
            color: whiteText
            font.family: "Consolas"
            font.pixelSize: window.contentTextSize
            wrapMode: TextEdit.Wrap
            verticalAlignment: TextEdit.AlignTop
            background: null
            padding: 10
            selectByMouse: true
            selectionColor: appTheme.primary
            selectedTextColor: appTheme.primaryText
        }
    }

    component FontSizeSetting: RowLayout {
        id: setting
        required property string title
        required property int size
        required property int minimum
        required property int maximum
        property alias editorName: sizeInput.editorName
        signal sizeEdited(int size)
        spacing: 10
        Layout.fillWidth: true
        Text {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: setting.title
            color: whiteText
            font.pixelSize: appTheme.uiPixels(12)
            font.weight: Font.DemiBold
            wrapMode: Text.Wrap
        }
        IntervalField {
            id: sizeInput
            theme: appTheme
            framed: true
            unit: "px"
            Layout.preferredWidth: Math.max(78, appTheme.uiPixels(78))
            Layout.preferredHeight: Math.max(28, appTheme.uiPixels(28))
            minimum: setting.minimum
            maximum: setting.maximum
            interval: setting.size
            hint: setting.title + " · " + minimum + "–" + maximum + " px"
            onIntervalEdited: (value) => setting.sizeEdited(value)
        }
    }

    Rectangle {
        id: shellBackdrop
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0.0; color: window.useNativeAcrylic ? appTheme.shellStart : appTheme.surface }
            GradientStop { position: 1.0; color: window.useNativeAcrylic ? appTheme.shellEnd : appTheme.workspace }
        }
    }

    Item {
        id: rootRect
        anchors.fill: parent
        clip: true

        FocusDismissLayer { focusRoot: rootRect }

        Rectangle {
            z: 11000
            visible: commandReorder.active
            x: commandReorder.ghostX
            y: commandReorder.ghostY
            width: commandReorder.ghostWidth
            height: commandReorder.ghostHeight
            radius: 10
            color: appTheme.raised
            border.color: clHighlight
            opacity: 0.94
            Column {
                anchors.fill: parent
                anchors.margins: 12
                spacing: 6
                Text { text: commandReorder.name; color: clText; font.pixelSize: appTheme.uiPixels(11); width: parent.width; elide: Text.ElideRight }
                Text {
                    text: commandReorder.payload
                    textFormat: Text.PlainText
                    color: whiteText
                    font.family: "Consolas"
                    font.pixelSize: appTheme.uiPixels(13)
                    width: parent.width
                    wrapMode: Text.Wrap
                    maximumLineCount: 4
                    elide: Text.ElideRight
                }
            }
        }
        Rectangle {
            z: 11001
            visible: commandReorder.active
            x: commandReorder.ghostX
            y: commandReorder.markerY
            width: commandReorder.ghostWidth
            height: 3
            radius: 1.5
            color: clHighlight
        }

        Rectangle {
            id: leftRail
            z: 200
            width: leftRailWidth
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            color: "transparent"

            Item {
                id: railNavigation
                objectName: "toolNavigation"
                x: 0
                y: bodyBg.y + 12
                width: parent.width
                height: railButtons.implicitHeight

                // 底层画布保持完全透明（避免与原生亚克力 shellBackdrop 二次叠加），仅承载静止底板与图标文字。
                Item {
                    id: railStage
                    anchors.fill: parent
                    z: 0

                    Rectangle {
                        id: railRestPlatter
                        z: 1
                        x: railGlass.centerX - railGlass.restWidth / 2
                        y: railGlass.centerY - railGlass.restHeight / 2
                        width: railGlass.restWidth
                        height: railGlass.restHeight
                        radius: 14
                        color: isDark ? Qt.rgba(1, 1, 1, 0.10) : Qt.rgba(0, 0, 0, 0.065)
                        opacity: (railGlass.currentIndex >= 0 ? 1 : 0) * Math.max(0, 1 - railGlass.lift * 1.4)
                        Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                    }

                    Column {
                        id: railButtons
                        z: 2
                        width: parent.width
                        spacing: 4

                        Repeater {
                            id: railRepeater
                            model: [
                                { panel: 0, symbol: "\uE839", label: "连接" },
                                { panel: 1, symbol: "\uE8A5", label: "指令" },
                                { panel: 4, symbol: "\uE8AB", label: "比对" },
                                { panel: 2, symbol: "\uE9D9", label: "码表" },
                                { panel: 3, symbol: "\uE713", label: "设置" }
                            ]
                            delegate: Item {
                                id: railButton
                                required property int index
                                required property var modelData
                                width: railButtons.width
                                height: railGlass.itemHeight
                                readonly property bool selected: railGlass.previewIndex === index

                                Rectangle {
                                    anchors.fill: parent
                                    anchors.leftMargin: 4
                                    anchors.rightMargin: 4
                                    anchors.topMargin: 2
                                    anchors.bottomMargin: 2
                                    radius: 14
                                    color: isDark ? "#ffffff" : "#000000"
                                    opacity: railGlass.hoveredIndex === railButton.index && !railButton.selected && railGlass.lift < 0.05 ? 0.055 : 0
                                    Behavior on opacity { NumberAnimation { duration: 140 } }
                                }

                                Item {
                                    anchors.centerIn: parent
                                    width: parent.width
                                    height: 23 + railLabel.height
                                    Text {
                                        width: parent.width
                                        height: 20
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                        text: railButton.modelData.symbol
                                        font.family: "Segoe Fluent Icons"
                                        font.pixelSize: 19
                                        color: railButton.selected ? clHighlight : clText
                                        Behavior on color { ColorAnimation { duration: 180 } }
                                    }
                                    Text {
                                        id: railLabel
                                        y: 23
                                        width: parent.width
                                        height: Math.max(11, implicitHeight)
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                        text: railButton.modelData.label
                                        font.pixelSize: appTheme.uiPixels(9)
                                        color: railButton.selected ? clHighlight : clText
                                        Behavior on color { ColorAnimation { duration: 180 } }
                                    }
                                }
                            }
                        }
                    }
                }

                LiquidGlassToolbar {
                    id: railGlass
                    z: 2
                    anchors.fill: parent
                    sourceItem: railStage
                    sourceRect: Qt.rect(0, 0, width, height)
                    baseColor: window.clToolSurface
                    currentIndex: railRepeater.model.findIndex(entry => entry.panel === sidePanel)
                    count: railRepeater.count
                    spacing: railButtons.spacing
                    dark: isDark
                    onActivated: (index, toggle) => {
                        const panel = railRepeater.model[index].panel
                        sidePanel = toggle && sidePanel === panel ? -1 : panel
                        if (sidePanel >= 0 && currentPageIndex !== 0)
                            currentPageIndex = 0
                    }
                }
            }
        }
        // 导航共用 rootRect 的磨砂底层，工作内容收在独立的实色圆角区域中。
        Rectangle {
            id: bodyBg
            anchors.left: leftRail.right
            anchors.top: titleBar.bottom
            anchors.bottom: statusBar.top
            anchors.right: parent.right
            anchors.leftMargin: 0
            anchors.rightMargin: 8
            anchors.bottomMargin: 4
            color: clWorkspace
            radius: 20
        }

        Rectangle {
            id: titleBar
            readonly property int controlHeight: 42
            readonly property int verticalInset: 3
            width: parent.width
            height: controlHeight + 2 * verticalInset
            color: "transparent"
            z: 100
            
            RowLayout {
                anchors.fill: parent
                anchors.topMargin: titleBar.verticalInset
                anchors.bottomMargin: titleBar.verticalInset
                spacing: 0

                Row {
                    Layout.fillHeight: true
                    Layout.leftMargin: leftRailWidth
                    spacing: 0
                    Repeater {
                        model: ["主控制台", "系统信息"]
                        Rectangle {
                            width: 110
                            height: titleBar.controlHeight
                            color: "transparent"
                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 6
                                anchors.topMargin: 7
                                anchors.bottomMargin: 7
                                radius: 8
                                color: isDark ? Qt.rgba(1, 1, 1, 0.065) : Qt.rgba(0, 0, 0, 0.045)
                                opacity: currentPageIndex === index ? 1 : 0
                                Behavior on opacity { NumberAnimation { duration: 160 } }
                            }
                            Text {
                                text: modelData
                                anchors.centerIn: parent
                                color: currentPageIndex === index ? whiteText : clText
                                font.pixelSize: appTheme.uiPixels(12)
                                font.bold: currentPageIndex === index
                            }
                            MouseArea { 
                                anchors.fill: parent
                                onClicked: {
                                    currentPageIndex = index 
                                }
                            }
                        }
                    }
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    WindowDragArea {
                        anchors.fill: parent
                        targetWindow: window
                        stateController: windowState
                    }
                }

                Row {
                    Layout.fillHeight: true
                    spacing: 0
                    
                    Text { 
                        text: "GEMINI SERIAL"
                        color: isDark ? Qt.rgba(255, 255, 255, 0.15) : Qt.rgba(0, 0, 0, 0.15)
                        font.pixelSize: appTheme.uiPixels(9)
                        font.bold: true
                        anchors.verticalCenter: parent.verticalCenter
                        rightPadding: 20
                    }

                    Button {
                        id: pinBtn
                        width: 40
                        height: titleBar.controlHeight
                        flat: true
                        padding: 0
                        readonly property bool isTop: window.stayOnTop
                        contentItem: Text { 
                            text: "\uE718"
                            font.family: "Segoe Fluent Icons"
                            font.pixelSize: 13
                            color: pinBtn.isTop ? clHighlight : (pinBtn.hovered ? whiteText : clText)
                            opacity: pinBtn.isTop ? 1.0 : (pinBtn.hovered ? 0.9 : 0.3)
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter 
                        }
                        background: Rectangle { 
                            anchors.fill: parent
                            anchors.margins: 4
                            color: pinBtn.hovered ? (isDark ? Qt.rgba(255, 255, 255, 0.08) : Qt.rgba(0, 0, 0, 0.06)) : "transparent"
                            radius: 8
                        }
                        onClicked: {
                            windowState.rememberGeometry()
                            windowState.restoring = true
                            window.stayOnTop = !window.stayOnTop
                            Qt.callLater(() => windowState.showPreferred())
                        }
                    }

                    Button {
                        id: themeBtn
                        objectName: "themeToggleButton"
                        Accessible.name: "主题外观"
                        width: 40
                        height: titleBar.controlHeight
                        flat: true
                        padding: 0
                        contentItem: Text { 
                            text: "\uE790"
                            font.family: "Segoe Fluent Icons"
                            font.pixelSize: 14
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter 
                            color: themeBtn.hovered ? clHighlight : whiteText
                        }
                        background: Rectangle { 
                            anchors.fill: parent
                            anchors.margins: 4
                            color: themeBtn.hovered ? (isDark ? Qt.rgba(255,255,255,0.08) : Qt.rgba(0,0,0,0.06)) : "transparent"
                            radius: 10
                        }
                        onClicked: {
                            themePopup.visible ? themePopup.close() : themePopup.open()
                        }
                    }

                    Button {
                        width: 45
                        height: titleBar.controlHeight
                        flat: true
                        padding: 0
                        contentItem: Text { 
                            text: "—"
                            color: clText
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter 
                        }
                        background: Rectangle { 
                            color: parent.hovered ? (isDark ? Qt.rgba(255, 255, 255, 0.08) : Qt.rgba(0, 0, 0, 0.06)) : "transparent"
                            radius: 8
                        }
                        onClicked: {
                            windowState.minimize()
                        }
                    }

                    Button {
                        width: 45
                        height: titleBar.controlHeight
                        flat: true
                        padding: 0
                        contentItem: Text { 
                            text: window.edgeToEdge ? "\uE923" : "\uE922"
                            font.family: "Segoe Fluent Icons"
                            color: clText
                            font.pixelSize: 12
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter 
                        }
                        background: Rectangle { 
                            color: parent.hovered ? (isDark ? Qt.rgba(255, 255, 255, 0.08) : Qt.rgba(0, 0, 0, 0.06)) : "transparent"
                            radius: 8
                        }
                        onClicked: {
                            windowState.toggleMaximized()
                        }
                    }

                    Button {
                        width: 45
                        height: titleBar.controlHeight
                        flat: true
                        padding: 0
                        contentItem: Text { 
                            text: "\uE8BB"
                            font.family: "Segoe Fluent Icons"
                            color: clText
                            font.pixelSize: 14
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter 
                        }
                        background: Rectangle { 
                            anchors.fill: parent
                            anchors.margins: 4
                            color: parent.hovered ? "#e81123" : "transparent"
                            radius: 8
                        }
                        onClicked: {
                            window.close()
                        }
                    }
                }
            }
        }

        SerialLogo {
            anchors.horizontalCenter: leftRail.horizontalCenter
            anchors.horizontalCenterOffset: 2
            anchors.verticalCenter: titleBar.verticalCenter
            width: 32
            height: 32
            strokeColor: window.whiteText
            z: 201
        }

        StackLayout {
            anchors.fill: bodyBg
            anchors.margins: 12
            currentIndex: currentPageIndex

            RowLayout {
                spacing: 0

                // ── 左侧面板：连接/指令/码表/设置/比对（互斥）──
                Rectangle {
                    id: sidePanelCard
                    Layout.preferredWidth: sidePanel < 0 ? 0 : effectiveSidePanelWidth
                    Layout.minimumWidth: Layout.preferredWidth
                    Layout.maximumWidth: Layout.preferredWidth
                    Behavior on Layout.preferredWidth { enabled: !sidePanelDragActive && !windowState.restoring; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                    Layout.fillHeight: true
                    visible: sidePanel >= 0 || width > 1
                    color: clToolSurface
                    radius: moduleRadius
                    border.color: clSurfaceLine
                    clip: true

                    // 空白和模块内边距也接收滚轮，指令编辑区仍优先处理自身滚动。
                    MouseArea {
                        anchors.fill: parent
                        z: -1
                        enabled: sidePanel === 1 && !commandReorder.active
                        acceptedButtons: Qt.NoButton
                        onWheel: (wheel) => {
                            var delta = wheel.pixelDelta.y
                            if (delta === 0) delta = wheel.angleDelta.y / 120 * 48
                            if (delta === 0) {
                                wheel.accepted = false
                                return
                            }
                            cmdListView.cancelFlick()
                            var minimum = cmdListView.originY
                            var maximum = minimum + Math.max(0, cmdListView.contentHeight - cmdListView.height)
                            cmdListView.contentY = Math.max(minimum, Math.min(maximum, cmdListView.contentY - delta))
                            wheel.accepted = true
                        }
                    }

                    StackLayout {
                        id: sidePanelStack
                        anchors.fill: parent
                        anchors.margins: 12
                        currentIndex: sidePanel > 0 ? 1 : 0

                        // Page 0: 连接配置
                    Flickable {
                        contentHeight: configColumn.implicitHeight
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                    ColumnLayout {
                        id: configColumn
                        anchors.left: parent.left
                        anchors.right: parent.right
                        spacing: 8
                        
                        SidePanelHeading { text: "连接配置" }

                        ColumnLayout {
                            spacing: 8
                            Layout.fillWidth: true
                            RowLayout {
                                Text { text: "选择端口"
                                 color: appTheme.muted
                                 font.pixelSize: appTheme.uiPixels(11)
                                 Layout.fillWidth: true }
                                UiButton {
                                    text: "刷新"
                                    glyph: "\uE72C"
                                    Layout.preferredHeight: 26
                                    hint: "重新扫描串口"
                                    onClicked: refreshPorts()
                                }
                            }
                            ConfigComboBox {
                                id: portCombo
                                objectName: "connectionPortSelector"
                                Layout.fillWidth: true
                                Layout.preferredHeight: 34
                                model: portList
                                textRole: "name"
                                portDetails: true
                                font.pixelSize: appTheme.uiPixels(13)
                                onActivated: (index) => settingsStore.setUiPreference("portName", portList[index].name)
                            }
                        }

                        ColumnLayout {
                            spacing: 8
                            Layout.fillWidth: true
                            Text { text: "通信波特率"
                             color: appTheme.muted
                             font.pixelSize: appTheme.uiPixels(11) }
                            ConfigComboBox {
                                id: baudCombo
                                Layout.fillWidth: true
                                Layout.preferredHeight: 34
                                model: [9600, 19200, 38400, 57600, 115200, 230400, 256000, 460800, 921600, 1000000, 2000000]
                                currentIndex: Math.max(0, model.indexOf(settingsStore.uiPreference("baudRate", 115200)))
                                onActivated: settingsStore.setUiPreference("baudRate", parseInt(currentText))
                                font.pixelSize: appTheme.uiPixels(13)
                            }
                        }

                        ColumnLayout {
                            spacing: 8
                            Layout.fillWidth: true
                            Text { text: "数据位"
                             color: appTheme.muted
                             font.pixelSize: appTheme.uiPixels(11) }
                            ConfigComboBox {
                                id: dataBitsCombo
                                Layout.fillWidth: true
                                Layout.preferredHeight: 32
                                model: [5, 6, 7, 8]
                                currentIndex: settingsStore.uiPreference("dataBitsIndex", 3)
                                onActivated: settingsStore.setUiPreference("dataBitsIndex", currentIndex)
                            }
                        }

                        RowLayout {
                            spacing: 8
                            Layout.fillWidth: true
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 4
                                Text { text: "停止位"; color: appTheme.muted; font.pixelSize: appTheme.uiPixels(10) }
                                ConfigComboBox {
                                    id: stopBitsCombo
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 34
                                    model: ["1", "1.5", "2"]
                                    currentIndex: settingsStore.uiPreference("stopBitsIndex", 0)
                                    onActivated: settingsStore.setUiPreference("stopBitsIndex", currentIndex)
                                }
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 4
                                Text { text: "校验位"; color: appTheme.muted; font.pixelSize: appTheme.uiPixels(10) }
                                ConfigComboBox {
                                    id: parityCombo
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 34
                                    model: ["None", "Odd", "Even", "Mark", "Space"]
                                    currentIndex: settingsStore.uiPreference("parityIndex", 0)
                                    onActivated: settingsStore.setUiPreference("parityIndex", currentIndex)
                                }
                            }
                        }

                        ColumnLayout {
                            spacing: 8
                            Layout.fillWidth: true
                            Text { text: "流控制"
                             color: appTheme.muted
                             font.pixelSize: appTheme.uiPixels(11) }
                            ConfigComboBox {
                                id: flowCombo
                                Layout.fillWidth: true
                                Layout.preferredHeight: 32
                                model: ["None", "Hardware", "Software"]
                                currentIndex: settingsStore.uiPreference("flowIndex", 0)
                                onActivated: settingsStore.setUiPreference("flowIndex", currentIndex)
                            }
                        }

                        UiButton {
                            id: connectBtn
                            font.pixelSize: appTheme.uiPixels(13)
                            font.weight: Font.DemiBold
                             Layout.fillWidth: true
                             Layout.preferredHeight: 45
                             text: serialManager.isOpen ? "断开当前连接" : "建立串口连接"
                            kind: serialManager.isOpen ? "tonal" : "primary"
                            glyph: "\uE839"
                            onClicked: {
                                if (serialManager.isOpen) {
                                    serialManager.closePort()
                                } else {
                                    serialManager.openPort(
                                        portCombo.currentText,
                                        parseInt(baudCombo.currentText),
                                        parseInt(dataBitsCombo.currentText),
                                        [1, 3, 2][stopBitsCombo.currentIndex],  // 对应 1、1.5、2 个停止位
                                        parityCombo.currentIndex,        // 0=None, 1=Odd, 2=Even, 3=Mark, 4=Space
                                        flowCombo.currentIndex           // 0=None, 1=HW, 2=SW
                                    )
                                }
                            }
                        }

                        Item { Layout.fillHeight: true }
                    }
                    } // Flickable

                        // Page 1: 指令/码表/设置/比对
                        StackLayout {
                            id: featurePanelStack
                            currentIndex: sidePanel >= 1 ? sidePanel - 1 : 0

                            // Tab 0: 指令 (Command Presets)
                            ColumnLayout {
                                spacing: 8

                                // Header
                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: Math.max(32, commandTheme.uiPixels(32))
                                    SidePanelHeading {
                                        font.pixelSize: commandTheme.uiPixels(15)
                                        text: "指令预设库"
                                    }
                                    Item { Layout.fillWidth: true }
                                    UiButton {
                                        theme: commandTheme
                                        glyph: "\uE710"
                                        text: "分组"
                                        Layout.preferredHeight: Math.max(32, commandTheme.uiPixels(32))
                                        font.pixelSize: commandTheme.uiPixels(12)
                                        enabled: commandStore.currentFile.length > 0 && !commandReorder.active
                                        onClicked: commandStore.addGroup("新分组")
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 4
                                    enabled: !commandReorder.active
                                    ConfigComboBox {
                                        id: commandFileCombo
                                        uiFontScale: commandTheme.uiFontScale
                                        objectName: "commandFileSelector"
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 40
                                        Layout.preferredHeight: Math.max(34, commandTheme.uiPixels(34))
                                        model: commandStore.files
                                        currentIndex: commandStore.files.indexOf(commandStore.currentFile)
                                        displayText: (commandStore.currentFile || "选择指令文件")
                                                     + (commandStore.hasUnsavedChanges ? " *" : "")
                                        Accessible.name: "当前指令文件"
                                        HintBubble {
                                            theme: commandTheme
                                            visible: commandFileCombo.hovered && !commandFileCombo.popup.visible
                                            text: commandStore.directory + "/" + commandStore.currentFile
                                        }
                                        onActivated: (index) => {
                                            var file = commandStore.files[index]
                                            window.prepareCommandLibraryChange()
                                            commandStore.selectFile(file)
                                            // 加载失败时仍显示原文件，避免选择框和实际内容不一致。
                                            currentIndex = Qt.binding(() => commandStore.files.indexOf(commandStore.currentFile))
                                        }
                                    }
                                    UiButton {
                                        theme: commandTheme
                                        glyph: "\uE710"
                                        hint: "新建指令文件"
                                        Layout.preferredWidth: Math.max(28, commandTheme.uiPixels(28))
                                        Layout.preferredHeight: Math.max(30, commandTheme.uiPixels(30))
                                        leftPadding: 0
                                        rightPadding: 0
                                        onClicked: {
                                            window.prepareCommandLibraryChange()
                                            commandStore.createFile()
                                        }
                                    }
                                    UiButton {
                                        theme: commandTheme
                                        objectName: "refreshCommandFiles"
                                        glyph: "\uE72C"
                                        hint: "刷新目录并重新读取当前文件"
                                        Layout.preferredWidth: Math.max(28, commandTheme.uiPixels(28))
                                        Layout.preferredHeight: Math.max(30, commandTheme.uiPixels(30))
                                        leftPadding: 0
                                        rightPadding: 0
                                        onClicked: window.refreshCommandFiles()
                                    }
                                    UiButton {
                                        theme: commandTheme
                                        glyph: "\uE8B7"
                                        hint: "打开 Commands 目录"
                                        Layout.preferredWidth: Math.max(28, commandTheme.uiPixels(28))
                                        Layout.preferredHeight: Math.max(30, commandTheme.uiPixels(30))
                                        leftPadding: 0
                                        rightPadding: 0
                                        onClicked: Qt.openUrlExternally(window.fileUrlFromLocalPath(commandStore.directory))
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    visible: text.length > 0
                                    text: commandStore.statusMessage
                                    color: commandStore.hasError ? appTheme.warning : appTheme.muted
                                    font.pixelSize: commandTheme.uiPixels(11)
                                    wrapMode: Text.Wrap
                                    maximumLineCount: 3
                                    elide: Text.ElideRight
                                    id: commandStatus
                                    HintBubble {
                                        theme: commandTheme
                                        visible: commandStatusHover.hovered
                                        text: commandStatus.text
                                    }
                                    HoverHandler { id: commandStatusHover }
                                }

                                // Search Box
                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: Math.max(36, commandTheme.uiPixels(36))
                                    radius: 8
                                    color: clInput
                                    border.color: clBorder
                                    border.width: 1

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        spacing: 0

                                        Text {
                                            text: "\uE721"
                                            font.family: "Segoe Fluent Icons"
                                            font.pixelSize: 13
                                            color: grayPlaceholder
                                        }

                                        TextField {
                                            id: cmdSearchField
                                            verticalAlignment: TextInput.AlignVCenter
                                            Layout.fillWidth: true
                                            placeholderText: "搜索指令..."
                                            placeholderTextColor: grayPlaceholder
                                            background: Rectangle { color: "transparent" }
                                            color: whiteText
                                            font.pixelSize: commandTheme.uiPixels(12)
                                            leftPadding: 8
                                            selectByMouse: true
                                        }
                                    }
                                }

                                // Command List
                                ListView {
                                    id: cmdListView
                                    interactive: !commandReorder.active
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    clip: true
                                    flickableDirection: Flickable.VerticalFlick
                                    boundsBehavior: Flickable.StopAtBounds
                                    spacing: 6
                                    model: commandStore.groups
                                    cacheBuffer: groupsCollapsedForReorder ? count * 46 : 320
                                    ScrollBar.vertical: SlimScrollBar { theme: commandTheme }

                                    delegate: ColumnLayout {
                                        id: groupDelegate
                                        width: cmdListView.width - 10
                                        height: groupsCollapsedForReorder ? 40 : implicitHeight
                                        spacing: 6
                                        opacity: groupHeaderRect.reorderHeld ? 0.45 : 1

                                        property var group: modelData
                                        property bool groupExpanded: !groupsCollapsedForReorder && foldedGroups[groupIndex] !== true
                                        property int groupIndex: index
                                        function flushEdits() {
                                            for (var i = 0; i < commandsRepeater.count; ++i) {
                                                var card = commandsRepeater.itemAt(i)
                                                if (card) card.commit()
                                            }
                                            commandStore.updateGroupName(groupIndex, groupNameField.text)
                                        }
                                        Connections {
                                            target: commandStore
                                            function onGroupRenamed(index, name) {
                                                if (index === groupDelegate.groupIndex) groupNameField.text = name
                                            }
                                        }

                                        // Group Header
                                        Rectangle {
                                            id: groupHeaderRect
                                            property bool reorderHeld: false
                                            property bool suppressClick: false
                                            readonly property string draftName: groupNameField.text
                                            readonly property string draftPayload: ""
                                            property point pressScenePosition
                                            property point latestScenePosition
                                            function flushCommit() {
                                                commandStore.updateGroupName(groupDelegate.groupIndex, groupNameField.text)
                                            }
                                            Layout.fillWidth: true
                                            height: 40
                                            radius: 10
                                            color: groupHeaderMouse.containsMouse ? appTheme.raised : appTheme.alpha(appTheme.raised, 0.72)
                                            border.color: appTheme.alpha(clHighlight, 0.18)
                                            border.width: 1
                                            clip: true
                                            Item {
                                                anchors.fill: parent
                                                z: 10
                                                PointHandler {
                                                    id: groupPointer
                                                    target: null
                                                    acceptedButtons: Qt.LeftButton
                                                    cursorShape: groupHeaderRect.reorderHeld ? Qt.ClosedHandCursor : undefined
                                                    onActiveChanged: {
                                                        if (active) {
                                                            groupHeaderRect.pressScenePosition = point.scenePosition
                                                            groupHeaderRect.latestScenePosition = point.scenePosition
                                                            for (var button of [groupAddButton, groupDeleteButton]) {
                                                                var local = button.mapFromItem(null, point.scenePosition.x, point.scenePosition.y)
                                                                if (button.contains(local)) return
                                                            }
                                                            groupHoldTimer.start()
                                                        } else {
                                                            groupHoldTimer.stop()
                                                            groupClickReset.start()
                                                            if (groupHeaderRect.reorderHeld) {
                                                                groupHeaderRect.reorderHeld = false
                                                                commandReorder.finish(groupHeaderRect.latestScenePosition, groupNameField.text, "")
                                                            }
                                                        }
                                                    }
                                                    onPointChanged: {
                                                        if (!active) return
                                                        groupHeaderRect.latestScenePosition = point.scenePosition
                                                        if (groupHeaderRect.reorderHeld) commandReorder.move(point.scenePosition)
                                                        else if (Math.abs(point.scenePosition.x - groupHeaderRect.pressScenePosition.x)
                                                                 + Math.abs(point.scenePosition.y - groupHeaderRect.pressScenePosition.y) > Qt.styleHints.startDragDistance)
                                                            groupHoldTimer.stop()
                                                    }
                                                }
                                                Timer {
                                                    id: groupHoldTimer
                                                    interval: 450
                                                    onTriggered: {
                                                        if (!groupPointer.active) return
                                                        groupHeaderRect.reorderHeld = true
                                                        groupHeaderRect.suppressClick = true
                                                        groupNameField.deselect()
                                                        groupHeaderRect.forceActiveFocus()
                                                        groupDragScrollY = cmdListView.contentY
                                                        groupDropIndex = -1
                                                        // 收起前保存所有已创建编辑器，避免延后提交随委托销毁而丢失。
                                                        for (var i = 0; i < cmdListView.count; ++i) {
                                                            var row = cmdListView.itemAtIndex(i)
                                                            if (row) row.flushEdits()
                                                        }
                                                        cmdListView.currentIndex = groupDelegate.groupIndex
                                                        groupsCollapsedForReorder = true
                                                        cmdListView.forceLayout()
                                                        var cursor = cmdListView.mapFromItem(null, groupHeaderRect.latestScenePosition.x,
                                                                                           groupHeaderRect.latestScenePosition.y)
                                                        cmdListView.contentY = Math.max(cmdListView.originY,
                                                            Math.min(groupDelegate.y + 20 - cursor.y,
                                                                cmdListView.originY + Math.max(0, cmdListView.contentHeight - cmdListView.height)))
                                                        var rows = {count: cmdListView.count, itemAt: function(i) { return cmdListView.itemAtIndex(i) }}
                                                        commandReorder.begin(-1, groupDelegate.groupIndex, cmdListView.contentItem, rows,
                                                                             groupHeaderRect, groupHeaderRect.latestScenePosition)
                                                    }
                                                }
                                                Timer { id: groupClickReset; interval: 0; onTriggered: groupHeaderRect.suppressClick = false }
                                            }
                                            Keys.onEscapePressed: commandReorder.cancel()
                                            Connections {
                                                target: window
                                                function onActiveChanged() {
                                                    if (!window.active) {
                                                        groupHoldTimer.stop()
                                                        groupHeaderRect.suppressClick = false
                                                        commandReorder.cancel()
                                                    }
                                                }
                                            }
                                            Rectangle {
                                                width: 3
                                                anchors.left: parent.left
                                                anchors.top: parent.top
                                                anchors.bottom: parent.bottom
                                                anchors.topMargin: 10
                                                anchors.bottomMargin: 10
                                                radius: 1.5
                                                color: clHighlight
                                            }

                                            MouseArea {
                                                id: groupHeaderMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                onClicked: {
                                                    if (groupHeaderRect.suppressClick) return
                                                    groupDelegate.flushEdits()
                                                    var folded = Object.assign({}, foldedGroups)
                                                    if (groupExpanded) folded[groupIndex] = true
                                                    else delete folded[groupIndex]
                                                    foldedGroups = folded
                                                }
                                            }

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 10
                                                anchors.rightMargin: 6
                                                spacing: 6

                                                Text {
                                                    text: groupExpanded ? "\uE838" : "\uE8B7"
                                                    color: clHighlight
                                                    font.family: "Segoe Fluent Icons"
                                                    font.pixelSize: 14
                                                }

                                                TextField {
                                                    id: groupNameField
                                                    verticalAlignment: TextInput.AlignVCenter
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    text: group.name
                                                    color: whiteText
                                                    font.bold: true
                                                    font.pixelSize: commandTheme.uiPixels(12)
                                                    background: Rectangle { color: "transparent" }
                                                    selectByMouse: true
                                                    readOnly: true
                                                    onEditingFinished: {
                                                        if (text !== group.name) commandStore.updateGroupName(index, text)
                                                        readOnly = true
                                                    }
                                                    MouseArea {
                                                        anchors.fill: parent
                                                        enabled: groupNameField.readOnly
                                                        onClicked: {
                                                            if (groupHeaderRect.suppressClick) return
                                                            groupNameField.readOnly = false
                                                            groupNameField.forceActiveFocus()
                                                            groupNameField.selectAll()
                                                        }
                                                    }
                                                }

                                                Text {
                                                    text: (group.commands || []).length
                                                    visible: groupHeaderRect.width >= 210
                                                    color: clText
                                                    font.family: "Consolas"
                                                    font.pixelSize: commandTheme.uiPixels(10)
                                                }
                                                Text {
                                                    text: groupExpanded ? "\uE70D" : "\uE76C"
                                                    color: clText
                                                    font.family: "Segoe Fluent Icons"
                                                    font.pixelSize: 10
                                                }

                                                UiButton {
                                                    theme: commandTheme
                                                    id: groupAddButton
                                                    glyph: "\uE710"
                                                    hint: "添加指令"
                                                    Layout.preferredWidth: Math.max(28, commandTheme.uiPixels(28))
                                                    Layout.preferredHeight: Math.max(28, commandTheme.uiPixels(28))
                                                    onClicked: commandStore.addCommand(index, "新指令", "", false)
                                                }

                                                UiButton {
                                                    theme: commandTheme
                                                    id: groupDeleteButton
                                                    glyph: "\uE74D"
                                                    hint: "删除分组"
                                                    kind: "danger"
                                                    Layout.preferredWidth: Math.max(28, commandTheme.uiPixels(28))
                                                    Layout.preferredHeight: Math.max(28, commandTheme.uiPixels(28))
                                                    onClicked: {
                                                        deleteType = "group"
                                                        targetGroupIdx = index
                                                        targetCmdIdx = -1
                                                        deleteConfirmOverlay.visible = true
                                                    }
                                                }
                                            }
                                        }

                                        // Commands under this group
                                        ColumnLayout {
                                            id: commandsColumn
                                            Layout.fillWidth: true
                                            Layout.leftMargin: 6
                                            visible: groupExpanded
                                            spacing: 6

                                            Repeater {
                                                id: commandsRepeater
                                                model: {
                                                    var groups = commandStore.groups
                                                    return groupExpanded && groupIndex >= 0 && groupIndex < groups.length
                                                        ? groups[groupIndex].commands : []
                                                }

                                                delegate: CommandCard {
                                                    id: commandCard
                                                    required property var modelData
                                                    required property int index
                                                    Layout.fillWidth: true
                                                    theme: commandTheme
                                                    payloadFontSize: window.contentTextSize
                                                    encoding: settingsStore.dataEncoding
                                                    backdropItem: rootRect
                                                    scrollContainer: cmdListView
                                                    commandName: modelData.name
                                                    payload: modelData.payload || ""
                                                    hexMode: modelData.isHex || false
                                                    loopSelected: checkedMap[mapKey] === true
                                                    property int groupIdx: parent.parent.groupIndex
                                                    property int cmdIdx: index
                                                    property string mapKey: groupIdx + ":" + cmdIdx
                                                    Connections {
                                                        target: commandStore
                                                        function onCommandChanged(groupIndex, commandIndex, command) {
                                                            if (groupIndex === commandCard.groupIdx && commandIndex === commandCard.cmdIdx)
                                                                commandCard.modelData = command
                                                        }
                                                    }
                                                    onEdited: (name, payload) => commandStore.updateCommand(groupIdx, cmdIdx, name, payload)
                                                    onSendRequested: (payload, hex) => window.sendCommand(payload, hex)
                                                    onFormatToggled: (name, payload) => commandStore.updateCommand(groupIdx, cmdIdx, name, payload, !hexMode)
                                                    onLoopToggled: {
                                                        var selected = Object.assign({}, checkedMap)
                                                        if (loopSelected) delete selected[mapKey]
                                                        else selected[mapKey] = true
                                                        checkedMap = selected
                                                    }
                                                    onReorderStarted: (position) => commandReorder.begin(groupIdx, cmdIdx, commandsColumn, commandsRepeater, commandCard, position)
                                                    onReorderMoved: (position) => commandReorder.move(position)
                                                    onReorderFinished: (position, name, payload) => commandReorder.finish(position, name, payload)
                                                    onReorderCanceled: commandReorder.cancel()
                                                    onDeleteRequested: {
                                                        deleteType = "command"
                                                        targetGroupIdx = groupIdx
                                                        targetCmdIdx = cmdIdx
                                                        deleteConfirmOverlay.visible = true
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    // Empty state
                                    Text {
                                        anchors.centerIn: parent
                                        visible: commandStore.groups.length === 0
                                        text: "暂无指令分组\n点击「分组」添加"
                                        color: grayPlaceholder
                                        font.pixelSize: commandTheme.uiPixels(12)
                                        horizontalAlignment: Text.AlignHCenter
                                    }
                                }

                                // Bottom Bar
                                RowLayout {
                                    id: commandBottomBar
                                    Layout.fillWidth: true
                                    spacing: 3
                                    clip: true
                                    readonly property int intervalWidth: Math.max(88, commandTheme.uiPixels(88))
                                    readonly property int fileButtonWidth: Math.max(30, commandTheme.uiPixels(22) + 8)
                                    readonly property bool showImportExport: width >= Math.max(230,
                                        intervalWidth + loopButton.Layout.minimumWidth + 2 * fileButtonWidth + 3 * spacing)

                                    IntervalControl {
                                        theme: commandTheme
                                        Layout.preferredWidth: Math.min(commandBottomBar.intervalWidth,
                                            commandBottomBar.width - loopButton.Layout.minimumWidth - commandBottomBar.spacing)
                                        Layout.preferredHeight: Math.max(28, commandTheme.uiPixels(28))
                                        interval: loopInterval
                                        onIntervalEdited: (milliseconds) => loopInterval = milliseconds
                                    }

                                    UiButton {
                                        theme: commandTheme
                                        id: loopButton
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: Math.max(54, implicitWidth)
                                        Layout.preferredWidth: 80
                                        Layout.preferredHeight: Math.max(24, commandTheme.uiPixels(24))
                                        clip: true
                                        text: loopSending ? "停止发送" : "循环发送"
                                        font.pixelSize: commandTheme.uiPixels(10)
                                        kind: loopSending ? "danger" : "primary"
                                        selected: loopSending
                                        leftPadding: 4
                                        rightPadding: 4
                                        onClicked: {
                                            if (loopSending) {
                                                loopSending = false
                                                loopIndex = -1
                                                loopTimer.stop()
                                            } else {
                                                startLoopSend()
                                            }
                                        }
                                    }

                                    UiButton {
                                        theme: commandTheme
                                        Layout.preferredWidth: commandBottomBar.fileButtonWidth
                                        Layout.minimumWidth: 0
                                        Layout.maximumWidth: commandBottomBar.fileButtonWidth
                                        Layout.preferredHeight: Math.max(24, commandTheme.uiPixels(20))
                                        text: "导入"
                                        kind: "tonal"
                                        clip: true
                                        visible: commandBottomBar.showImportExport
                                        enabled: commandBottomBar.showImportExport
                                        font.pixelSize: commandTheme.uiPixels(11)
                                        leftPadding: 4
                                        rightPadding: 4
                                        onClicked: importFileDialog.open()
                                    }

                                    UiButton {
                                        theme: commandTheme
                                        Layout.preferredWidth: commandBottomBar.fileButtonWidth
                                        Layout.minimumWidth: 0
                                        Layout.maximumWidth: commandBottomBar.fileButtonWidth
                                        Layout.preferredHeight: Math.max(24, commandTheme.uiPixels(20))
                                        text: "导出"
                                        kind: "tonal"
                                        clip: true
                                        visible: commandBottomBar.showImportExport
                                        enabled: commandBottomBar.showImportExport
                                        font.pixelSize: commandTheme.uiPixels(11)
                                        leftPadding: 4
                                        rightPadding: 4
                                        onClicked: {
                                            exportFileDialog.currentFile = defaultExportFileUrl(commandExportFileName())
                                            exportFileDialog.open()
                                        }
                                    }
                                }
                            }

                            // Tab 1: 码表 (Code Table + Converter)
                            Flickable {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                contentHeight: codeTableColumn.implicitHeight
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds
                                flickableDirection: Flickable.VerticalFlick

                                ColumnLayout {
                                    id: codeTableColumn
                                    spacing: 8
                                    anchors.left: parent.left
                                    anchors.right: parent.right

                                SidePanelHeading {
                                    text: "码表工具"
                                }

                                // 进制转换器
                                Rectangle {
                                    Layout.fillWidth: true
                                    height: 180
                                    radius: 10
                                    color: clInput
                                    border.color: clBorder
                                    border.width: 1
                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.margins: 10
                                        spacing: 6
                                        Text { text: "进制转换"; color: clText; font.pixelSize: appTheme.uiPixels(11); font.bold: true }
                                        TextField {
                                            id: converterInput
                                            verticalAlignment: TextInput.AlignVCenter
                                            Layout.fillWidth: true
                                            placeholderText: "输入数值..."
                                            placeholderTextColor: grayPlaceholder
                                            color: whiteText
                                            font.family: "Consolas"
                                            font.pixelSize: appTheme.uiPixels(13)
                                            background: Rectangle { color: clCard; radius: 6; border.color: converterInput.activeFocus ? clHighlight : clBorder }
                                            selectByMouse: true
                                            onTextChanged: {
                                                var val = parseInt(text)
                                                if (!isNaN(val)) {
                                                    hexOut.text = "0x" + val.toString(16).toUpperCase()
                                                    decOut.text = val.toString()
                                                    octOut.text = "0o" + val.toString(8)
                                                    binOut.text = "0b" + val.toString(2)
                                                } else {
                                                    hexOut.text = "-"; decOut.text = "-"; octOut.text = "-"; binOut.text = "-"
                                                }
                                            }
                                        }
                                        GridLayout {
                                            columns: 2; columnSpacing: 8; rowSpacing: 4
                                            Layout.fillWidth: true
                                            Text { text: "HEX"; color: clText; font.pixelSize: appTheme.uiPixels(10); font.bold: true }
                                            Text { id: hexOut; text: "-"; color: whiteText; font.pixelSize: appTheme.uiPixels(11); font.family: "Consolas"; Layout.fillWidth: true }
                                            Text { text: "DEC"; color: clText; font.pixelSize: appTheme.uiPixels(10); font.bold: true }
                                            Text { id: decOut; text: "-"; color: whiteText; font.pixelSize: appTheme.uiPixels(11); font.family: "Consolas"; Layout.fillWidth: true }
                                            Text { text: "OCT"; color: clText; font.pixelSize: appTheme.uiPixels(10); font.bold: true }
                                            Text { id: octOut; text: "-"; color: whiteText; font.pixelSize: appTheme.uiPixels(11); font.family: "Consolas"; Layout.fillWidth: true }
                                            Text { text: "BIN"; color: clText; font.pixelSize: appTheme.uiPixels(10); font.bold: true }
                                            Text { id: binOut; text: "-"; color: whiteText; font.pixelSize: appTheme.uiPixels(11); font.family: "Consolas"; Layout.fillWidth: true; wrapMode: Text.Wrap }
                                        }
                                    }
                                }

                                Rectangle { Layout.fillWidth: true; height: 1; color: clBorder; opacity: 0.3 }

                                // ASCII码表
                                Text { text: "ASCII 码表"; color: clText; font.pixelSize: appTheme.uiPixels(11); font.bold: true }
                                ListView {
                                    Layout.fillWidth: true
                                    height: 128 * 22
                                    clip: true
                                    spacing: 1
                                    model: 128
                                    delegate: Rectangle {
                                        width: parent ? parent.width : 0
                                        height: 22
                                        color: index % 2 === 0 ? clCard : clInput
                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 8
                                            anchors.rightMargin: 8
                                            spacing: 10
                                            Text { text: index; color: clText; font.pixelSize: appTheme.uiPixels(10); font.family: "Consolas"; Layout.preferredWidth: 30 }
                                            Text { text: "0x" + index.toString(16).toUpperCase().padStart(2, '0'); color: appTheme.muted; font.pixelSize: appTheme.uiPixels(10); font.family: "Consolas"; Layout.preferredWidth: 35 }
                                            Text {
                                                text: {
                                                    if (index < 32) return ["NUL","SOH","STX","ETX","EOT","ENQ","ACK","BEL","BS","HT","LF","VT","FF","CR","SO","SI","DLE","DC1","DC2","DC3","DC4","NAK","SYN","ETB","CAN","EM","SUB","ESC","FS","GS","RS","US"][index]
                                                    if (index === 32) return "SPACE"
                                                    if (index === 127) return "DEL"
                                                    return String.fromCharCode(index)
                                                }
                                                color: whiteText; font.pixelSize: appTheme.uiPixels(10); font.family: "Consolas"
                                            }
                                            Item { Layout.fillWidth: true }
                                            Text { text: index >= 32 && index < 127 ? String.fromCharCode(index) : ""; color: clText; font.pixelSize: appTheme.uiPixels(10) }
                                        }
                                    }
                                }
                            }
                            }

                            // Tab 2: 设置 (Settings)
                            Flickable {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                contentHeight: settingsColumn.implicitHeight
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds
                                flickableDirection: Flickable.VerticalFlick
                                ScrollBar.vertical: SlimScrollBar { theme: appTheme }

                                ColumnLayout {
                                    id: settingsColumn
                                    spacing: 8
                                    anchors.left: parent.left
                                    anchors.right: parent.right

                                SidePanelHeading {
                                    text: "设置"
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: fontSettings.implicitHeight + 20
                                    color: appTheme.alpha(appTheme.block, 0.55)
                                    radius: 10
                                    border.color: clBorder
                                    ColumnLayout {
                                        id: fontSettings
                                        anchors.fill: parent
                                        anchors.margins: 10
                                        spacing: 8
                                        FontSizeSetting {
                                            editorName: "interfaceSizeInput"
                                            title: "界面字号"
                                            size: window.interfaceTextSize
                                            minimum: 10
                                            maximum: 20
                                            onSizeEdited: (value) => window.interfaceTextSize = value
                                        }
                                        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: clBorder }
                                        FontSizeSetting {
                                            editorName: "contentSizeInput"
                                            title: "数据字号"
                                            size: window.contentTextSize
                                            minimum: 8
                                            maximum: 32
                                            onSizeEdited: (value) => window.contentTextSize = value
                                        }
                                    }
                                }
                                Text { text: "接收分包"; color: clText; font.pixelSize: appTheme.uiPixels(11); font.bold: true }
                                ModeSwitch {
                                    Layout.fillWidth: true
                                    model: ["按时间", "按字节"]
                                    currentIndex: window.receivePacketMode
                                    onActivated: (index) => window.receivePacketMode = index
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    Text {
                                        Layout.fillWidth: true
                                        text: window.receivePacketMode === 0 ? "时间窗口" : "余包等待"
                                        color: clText; font.pixelSize: appTheme.uiPixels(11)
                                    }
                                    IntervalField {
                                        theme: appTheme
                                        interval: window.receivePacketMs
                                        minimum: 1; maximum: 10000
                                        onIntervalEdited: (value) => window.receivePacketMs = value
                                    }
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    visible: window.receivePacketMode === 1
                                    Text { Layout.fillWidth: true; text: "每包大小"; color: clText; font.pixelSize: appTheme.uiPixels(11) }
                                    IntervalField {
                                        theme: appTheme
                                        interval: window.receivePacketBytes
                                        minimum: 1; maximum: 65536; unit: "B"
                                        hint: "1–65536 字节"
                                        onIntervalEdited: (value) => window.receivePacketBytes = value
                                    }
                                }

                                // 行尾模式
                                ColumnLayout {
                                    spacing: 6
                                    Layout.fillWidth: true
                                    Text { text: "行尾模式"; color: clText; font.pixelSize: appTheme.uiPixels(11); font.bold: true }
                                    ModeSwitch {
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 32
                                        model: ["无", "LF", "CR", "CRLF"]
                                        currentIndex: settingsStore.lineEndingMode
                                        onActivated: (index) => settingsStore.lineEndingMode = index
                                    }
                                }

                                Rectangle { Layout.fillWidth: true; height: 1; color: clBorder; opacity: 0.3 }

                                // 数据编码
                                ColumnLayout {
                                    spacing: 6
                                    Layout.fillWidth: true
                                    Text { text: "数据编码"; color: clText; font.pixelSize: appTheme.uiPixels(11); font.bold: true }
                                    ConfigComboBox {
                                        id: encodingCombo
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 36
                                        model: ["UTF-8", "GBK", "GB2312", "ASCII", "ISO-8859-1"]
                                        currentIndex: Math.max(0, model.indexOf(settingsStore.dataEncoding))
                                        onActivated: settingsStore.dataEncoding = currentText
                                    }
                                }

                                Rectangle { Layout.fillWidth: true; height: 1; color: clBorder; opacity: 0.3 }

                                // 串口参数 (只读显示)
                                ColumnLayout {
                                    spacing: 6
                                    Layout.fillWidth: true
                                    Text { text: "串口参数"; color: clText; font.pixelSize: appTheme.uiPixels(11); font.bold: true }
                                    GridLayout {
                                        columns: 2
                                        columnSpacing: 12
                                        rowSpacing: 6
                                        Layout.fillWidth: true
                                        Text { text: "数据位"; color: appTheme.muted; font.pixelSize: appTheme.uiPixels(11) }
                                        Text { text: "8"; color: whiteText; font.pixelSize: appTheme.uiPixels(12); font.family: "Consolas" }
                                        Text { text: "停止位"; color: appTheme.muted; font.pixelSize: appTheme.uiPixels(11) }
                                        Text { text: "1"; color: whiteText; font.pixelSize: appTheme.uiPixels(12); font.family: "Consolas" }
                                        Text { text: "校验位"; color: appTheme.muted; font.pixelSize: appTheme.uiPixels(11) }
                                        Text { text: "None"; color: whiteText; font.pixelSize: appTheme.uiPixels(12); font.family: "Consolas" }
                                        Text { text: "流控"; color: appTheme.muted; font.pixelSize: appTheme.uiPixels(11) }
                                        Text { text: "None"; color: whiteText; font.pixelSize: appTheme.uiPixels(12); font.family: "Consolas" }
                                    }
                                }

                                Rectangle { Layout.fillWidth: true; height: 1; color: clBorder; opacity: 0.3 }

                                // 十进制模式
                                RowLayout {
                                    Layout.fillWidth: true
                                    Text { text: "启用十进制显示模式"; color: clText; font.pixelSize: appTheme.uiPixels(12); Layout.fillWidth: true }
                                    Rectangle {
                                        width: 44; height: 24; radius: 12
                                        color: settingsStore.hasDecimalMode ? clHighlight : (isDark ? Qt.rgba(255,255,255,0.2) : Qt.rgba(0,0,0,0.15))
                                        Rectangle {
                                            width: 20; height: 20; radius: 10
                                            color: settingsStore.hasDecimalMode ? appTheme.primaryText : whiteText
                                            anchors.verticalCenter: parent.verticalCenter
                                            x: settingsStore.hasDecimalMode ? parent.width - 22 : 2
                                            Behavior on x { NumberAnimation { duration: 150 } }
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            onClicked: settingsStore.hasDecimalMode = !settingsStore.hasDecimalMode
                                        }
                                    }
                                }

                                Item { Layout.fillHeight: true }
                            }
                            }
                            ColumnLayout {
                                spacing: 10
                                CompareInput {
                                    id: compareInputA
                                    editorName: "compareInputA"
                                    placeholder: "键入比对内容A"
                                }
                                CompareInput {
                                    id: compareInputB
                                    editorName: "compareInputB"
                                    placeholder: "键入比对内容B"
                                }
                            }
                        }
                    }
                }

                // 整条模块间隙均可拖动，提示柄位于间隙中央。
                Item {
                    Layout.preferredWidth: sidePanel < 0 && !sidePanelDragActive ? 0 : panelGap
                    Behavior on Layout.preferredWidth { enabled: !sidePanelDragActive && !windowState.restoring; NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                    Layout.fillHeight: true
                    visible: sidePanel >= 0 || sidePanelDragActive || width > 1

                    PanelDivider {
                        id: sidePanelResizeHandle
                        anchors.fill: parent
                        enabled: sidePanel >= 0 || sidePanelDragActive
                        accentColor: clHighlight
                        onResizeStarted: {
                            sidebarResize.savedPanel = sidePanel
                            sidebarResize.savedWidth = sidePanelWidth
                            sidebarResize.begin(sidePanelCard.width)
                        }
                        onResizeMoved: (delta) => sidebarResize.move(delta)
                        onResizeFinished: {
                            sidebarResize.end()
                            if (sidePanel < 0) sidePanelWidth = sidebarResize.savedWidth
                            if (sidePanel >= 0) settingsStore.sidePanelWidth = sidePanelWidth
                        }
                    }
                }

                CompareWorkspace {
                    id: compareWorkspace
                    visible: sidePanel === 4
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumWidth: 0
                    theme: appTheme
                    textSize: window.contentTextSize
                    textA: compareInputA.text
                    textB: compareInputB.text
                }

                ColumnLayout {
                    id: centerColumn
                    visible: sidePanel !== 4
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumWidth: 0
                    spacing: 0
                    clip: true

                    Rectangle {
                        id: terminalCard
                         Layout.fillWidth: true
                         Layout.fillHeight: true
                         Layout.minimumHeight: minTerminalHeight
                         color: clCanvas
                         radius: moduleRadius
                         border.color: clSurfaceLine
                         clip: true
                        ColumnLayout {
                            anchors.fill: parent
                             anchors.margins: 16
                             spacing: 10
                            RowLayout {
                                Text { text: "数据终端"
                                 color: clText
                                 font.pixelSize: appTheme.uiPixels(11)
                                 font.bold: true }
                                Item { Layout.fillWidth: true }

                                // 自动滚动开关
                                UiButton {
                                    visible: terminalCard.width >= 450
                                    text: "时间戳"
                                    selected: globalTimestamp
                                    hint: "接收包首字节或本次写入完成的时间"
                                    onClicked: globalTimestamp = !globalTimestamp
                                }
                                UiButton {
                                    id: scrollToggle
                                    text: terminalCard.width >= 350 ? (autoScroll ? "跟随" : "已锁定") : ""
                                    glyph: autoScroll ? "\uE74B" : "\uE72E"
                                    selected: !autoScroll
                                    hint: autoScroll ? "自动跟随新数据，点击锁定位置" : "滚动已锁定，点击恢复跟随"
                                    onClicked: autoScroll = !autoScroll
                                }

                                UiButton { text: terminalCard.width >= 350 ? "清除" : ""
                                 objectName: "clearTerminalButton"
                                 glyph: "\uE74D"
                                 hint: "清除终端记录并重置收发统计"
                                 onClicked: window.clearTerminal() }
                            }
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 1
                                color: clSurfaceLine
                            }
                            Rectangle {
                                Layout.fillWidth: true
                                 Layout.fillHeight: true
                                 color: "transparent"
                                ListView {
                                    id: terminalView
                                    objectName: "terminalMessageList"
                                     anchors.fill: parent
                                     anchors.rightMargin: 12
                                     anchors.topMargin: 4
                                     model: ListModel { id: terminalModel }
                                     spacing: 10
                                     clip: true
                                     boundsBehavior: Flickable.StopAtBounds
                                    ScrollBar.vertical: SlimScrollBar {
                                        theme: appTheme
                                        parent: terminalView.parent
                                        anchors.top: parent.top
                                        anchors.bottom: parent.bottom
                                        anchors.right: parent.right
                                    }
                                    delegate: Column {
                                        id: terminalMessageDelegate
                                        width: terminalView.width
                                         spacing: 3
                                         property bool expanded: false
                                        RowLayout {
                                            width: parent.width
                                             layoutDirection: model.isSent ? Qt.RightToLeft : Qt.LeftToRight
                                             spacing: 6
                                            Text { text: model.timestamp
                                             font.pixelSize: appTheme.uiPixels(9)
                                             color: appTheme.muted
                                             visible: globalTimestamp
                                             MouseArea {
                                                 anchors.fill: parent
                                                 onDoubleClicked: {
                                                     var txt = model.isHexMode ? model.contentHex : model.contentAscii
                                                     serialManager.copyToClipboard(txt)
                                                 }
                                             } }
                                            Rectangle {
                                                width: 38
                                                 height: 16
                                                 radius: 4
                                                 border.width: 0
                                                 color: appTheme.block
                                                Text { text: model.isHexMode ? "HEX" : "TXT"
                                                 anchors.centerIn: parent
                                                 font.pixelSize: appTheme.uiPixels(8)
                                                 font.bold: true
                                                 color: clText }
                                                MouseArea { anchors.fill: parent
                                                 onClicked: { model.isHexMode = !model.isHexMode } }
                                            }
                                            Text {
                                                objectName: "terminalMessageByteCount"
                                                text: model.byteCount + " B"
                                                font.pixelSize: appTheme.uiPixels(9)
                                                color: appTheme.secondary
                                            }
                                            Item { Layout.fillWidth: true }
                                        }
                                        Row {
                                            id: msgRow
                                            width: parent.width
                                             layoutDirection: model.isSent ? Qt.RightToLeft : Qt.LeftToRight
                                            Rectangle {
                                                width: msgText.width + 30
                                                 height: Math.max(msgCol.height + 12, 24)
                                                 radius: 16
                                                 color: model.isSent ? appTheme.selection : appTheme.block
                                                Column {
                                                    id: msgCol
                                                    anchors.centerIn: parent
                                                    spacing: 3
                                                    TerminalMessageText {
                                                        id: msgText
                                                        theme: appTheme
                                                        text: model.isHexMode ? model.contentHex : model.contentAscii
                                                        maximumWidth: terminalView.width * 0.75
                                                        expanded: terminalMessageDelegate.expanded
                                                        hexMode: model.isHexMode
                                                        encoding: model.encoding
                                                        textSize: window.contentTextSize
                                                    }
                                                    Text { id: msgToggle
                                                     visible: expanded || msgText.truncated
                                                     text: expanded ? "收起 ▴" : msgText.paged ? "分页查看 ▾" : "展开全文 ▾"
                                                     color: clText
                                                     font.pixelSize: appTheme.uiPixels(9)
                                                     MouseArea {
                                                         anchors.fill: parent
                                                         cursorShape: Qt.PointingHandCursor
                                                         onClicked: expanded = !expanded
                                                     }
                                                    }
                                                    Flow {
                                                        width: msgText.width
                                                        spacing: 4
                                                        visible: terminalMessageDelegate.expanded && msgText.paged
                                                        UiButton {
                                                            text: "上一页"
                                                            enabled: msgText.page > 0
                                                            onClicked: --msgText.page
                                                        }
                                                        Text {
                                                            text: (msgText.page + 1) + " / " + msgText.pageCount
                                                            color: clText
                                                            font.pixelSize: appTheme.uiPixels(10)
                                                            height: 30
                                                            verticalAlignment: Text.AlignVCenter
                                                        }
                                                        UiButton {
                                                            text: "下一页"
                                                            enabled: msgText.page + 1 < msgText.pageCount
                                                            onClicked: ++msgText.page
                                                        }
                                                        UiButton {
                                                            text: "复制全文"
                                                            onClicked: serialManager.copyToClipboard(msgText.text)
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Item {
                        id: terminalSendResizeHandle
                        Layout.fillWidth: true
                        Layout.preferredHeight: terminalSendGap

                        PanelDivider {
                            id: terminalSendResizeMouse
                            anchors.fill: parent
                            vertical: false
                            accentColor: clHighlight
                            property int startHeight: 0
                            onResizeStarted: startHeight = sendCard.height
                            onResizeMoved: (delta) => {
                                sendPanelHeight = Math.max(minSendPanelHeight, Math.min(maxSendPanelHeight, startHeight - delta))
                            }
                        }
                    }

                    Rectangle {
                        id: sendCard
                        clip: true
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.minimumHeight: minSendPanelHeight
                        Layout.maximumHeight: maxSendPanelHeight
                        Layout.preferredHeight: sendPanelHeight
                        color: clToolSurface
                        radius: moduleRadius
                        border.color: sendInput.activeFocus ? Qt.rgba(clHighlight.r, clHighlight.g, clHighlight.b, 0.38) : clSurfaceLine
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 16
                            spacing: 12
                            RowLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 8
                                clip: true

                                Item {
                                    id: rxModeControl
                                    Layout.preferredWidth: showRxModeControl ? 112 * toolbarSizeFactor : 0
                                    Layout.minimumWidth: 0
                                    Layout.preferredHeight: 30
                                    opacity: showRxModeControl ? 1 : 0
                                    enabled: showRxModeControl
                                    clip: true
                                    Behavior on Layout.preferredWidth { enabled: !windowState.restoring; NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                    Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                                    RowLayout {
                                        anchors.fill: parent
                                        spacing: 6
                                        Text { text: "接收"; color: appTheme.muted; font.pixelSize: appTheme.uiPixels(10) }
                                        ModeSwitch {
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 28
                                            model: ["TXT", "HEX"]
                                            currentIndex: globalRxHex ? 1 : 0
                                            onActivated: (index) => globalRxHex = index === 1
                                        }
                                    }
                                }

                                Item {
                                    id: txModeControl
                                    Layout.preferredWidth: showTxModeControl ? 150 * toolbarSizeFactor : 0
                                    Layout.minimumWidth: 0
                                    Layout.preferredHeight: 30
                                    opacity: showTxModeControl ? 1 : 0
                                    enabled: showTxModeControl
                                    clip: true
                                    Behavior on Layout.preferredWidth { enabled: !windowState.restoring; NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                    Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                                    RowLayout {
                                        anchors.fill: parent
                                        spacing: 6
                                        Text { text: "发送"; color: appTheme.muted; font.pixelSize: appTheme.uiPixels(10) }
                                        ModeSwitch {
                                            objectName: "sendModeControl"
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 28
                                            model: ["TXT", "HEX", "JOIN"]
                                            currentIndex: inputSender.mode
                                            onActivated: (index) => inputSender.setMode(index)
                                            HoverHandler { id: sendModeHover }
                                            HintBubble {
                                                theme: appTheme
                                                visible: inputSender.joinMode && sendModeHover.hovered
                                                text: "JOIN 执行简单 C++ 语句并发送 cout 输出。支持定宽整数、变量、if、for、while 和常用流格式。"
                                            }
                                        }
                                    }
                                }

                                Item {
                                    id: timeControl
                                    Layout.preferredWidth: showTimeControl ? 88 * toolbarSizeFactor : 0
                                    Layout.minimumWidth: 0
                                    Layout.preferredHeight: 30
                                    opacity: showTimeControl ? 1 : 0
                                    enabled: showTimeControl
                                    clip: true
                                    Behavior on Layout.preferredWidth { enabled: !windowState.restoring; NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                    Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                                    IntervalControl {
                                        anchors.fill: parent
                                        interval: sendInterval
                                        onIntervalEdited: (milliseconds) => sendInterval = milliseconds
                                    }
                                }

                                Item {
                                    id: autoControl
                                    Layout.preferredWidth: showAutoControl ? Math.max(64, repeatButton.implicitWidth) : 0
                                    Layout.minimumWidth: 0
                                    Layout.preferredHeight: 30
                                    opacity: showAutoControl ? 1 : 0
                                    enabled: showAutoControl
                                    clip: true
                                    Behavior on Layout.preferredWidth { enabled: !windowState.restoring; NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                    Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                                    UiButton {
                                        id: repeatButton
                                        anchors.fill: parent
                                        text: autoSending ? "停止发送" : "循环发送"
                                        kind: autoSending ? "danger" : "primary"
                                        selected: autoSending
                                        hint: autoSending ? "停止定时发送" : "按设定间隔重复发送"
                                        onClicked: {
                                            inputSender.toggleRepeat()
                                        }
                                    }
                                }

                                Text {
                                    id: sendNotice
                                    objectName: "sendNotice"
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    Layout.leftMargin: text.length > 0 && showAutoControl ? 8 : 0
                                    Layout.alignment: Qt.AlignVCenter
                                    text: inputSender.notice || inputSender.inputError
                                          || (inputSender.needsConversion ? inputSender.conversionNotice
                                              : (inputSender.mode === 0 && settingsStore.lineEndingMode > 0
                                                  ? "TXT 行尾：" + window.lineEndings[settingsStore.lineEndingMode] : ""))
                                    color: inputSender.notice || inputSender.inputError || inputSender.needsConversion
                                           ? appTheme.warning : clText
                                    font.pixelSize: appTheme.uiPixels(11)
                                    wrapMode: Text.WrapAnywhere
                                    maximumLineCount: 2
                                    elide: Text.ElideRight
                                    HoverHandler { id: sendNoticeHover }
                                    HintBubble { theme: appTheme; visible: sendNotice.truncated && sendNoticeHover.hovered; text: sendNotice.text }
                                }

                                Item {
                                    id: checksumControl
                                    Layout.preferredWidth: showChecksumControl ? 90 * toolbarSizeFactor : 0
                                    Layout.minimumWidth: 0
                                    Layout.preferredHeight: 30
                                    opacity: showChecksumControl ? 1 : 0
                                    enabled: showChecksumControl
                                    clip: true
                                    Behavior on Layout.preferredWidth { enabled: !windowState.restoring; NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                    Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                                    ConfigComboBox {
                                        id: checksumCombo
                                        anchors.fill: parent
                                        model: ["无校验", "异或 BCC", "Sum8", "CRC16"]
                                        currentIndex: settingsStore.uiPreference("checksum", 0)
                                        onCurrentIndexChanged: if (window.layoutReady) settingsStore.setUiPreference("checksum", currentIndex)
                                        font.pixelSize: appTheme.uiPixels(11)
                                    }
                                }
                            }
                            Rectangle {
                                Layout.fillWidth: true
                                 Layout.fillHeight: true
                                 color: "transparent"
                                RowLayout {
                                    anchors.fill: parent
                                    spacing: 8
                                    clip: true
                                    ScrollView {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        Layout.fillHeight: true
                                        clip: true
                                        contentWidth: availableWidth
                                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                                        ScrollBar.vertical: SlimScrollBar { theme: appTheme; interactive: true }
                                        TextArea {
                                            id: sendInput
                                            readonly property bool countsBytes: true
                                            readonly property bool countsHexBytes: window.globalTxHex
                                            readonly property color literalColor: appTheme.primary
                                            readonly property bool spacedHexBytes: false
                                            readonly property string byteEncoding: settingsStore.dataEncoding
                                            objectName: "sendMessageInput"
                                            Accessible.name: "发送内容"
                                            color: whiteText
                                            font.family: "Consolas"
                                            font.pixelSize: window.contentTextSize
                                            textFormat: TextEdit.PlainText
                                            padding: 6
                                            selectByMouse: true
                                            selectionColor: appTheme.primary
                                            selectedTextColor: appTheme.primaryText
                                            verticalAlignment: TextEdit.AlignTop
                                            Keys.priority: Keys.BeforeItem
                                            placeholderText: inputSender.joinMode ? 'uint16_t id = 255;\nstd::cout << "ID=" << std::hex << id << std::endl;'
                                                : globalTxHex ? 'HEX 字节或带双引号的文字，例如 01 "AT" 0D' : "键入内容并发送..."
                                            placeholderTextColor: grayPlaceholder
                                            background: null
                                            wrapMode: TextArea.Wrap
                                            function refreshLiteralHighlight() {
                                                serialManager.setQuotedTextHighlight(textDocument, countsHexBytes, literalColor)
                                            }
                                            Component.onCompleted: refreshLiteralHighlight()
                                            onCountsHexBytesChanged: refreshLiteralHighlight()
                                            onLiteralColorChanged: refreshLiteralHighlight()
                                            Keys.onUpPressed: function(event) {
                                                if (sendInput.cursorPosition === 0 || sendInput.text === "") {
                                                    navigateHistory("up")
                                                    event.accepted = true
                                                } else {
                                                    event.accepted = false
                                                }
                                            }
                                            Keys.onDownPressed: function(event) {
                                                if (historyIndex >= 0) {
                                                    navigateHistory("down")
                                                    event.accepted = true
                                                } else {
                                                    event.accepted = false
                                                }
                                            }
                                            function handleEnter(event) {
                                                if (inputMethodComposing) { event.accepted = false; return }
                                                if (event.modifiers & Qt.ShiftModifier) {
                                                    const position = selectionStart
                                                    if (selectionEnd > position) remove(position, selectionEnd)
                                                    insert(position, "\n")
                                                    cursorPosition = position + 1
                                                } else if (!event.isAutoRepeat) {
                                                    doSend()
                                                }
                                                event.accepted = true
                                            }
                                            Keys.onReturnPressed: (event) => handleEnter(event)
                                            Keys.onEnterPressed: (event) => handleEnter(event)
                                        }
                                    }
                                    Rectangle { Layout.preferredWidth: (checksumCombo.currentIndex > 0 && sendCard.width >= 165) ? 50 : 0
                                     Layout.minimumWidth: 0
                                     Layout.fillHeight: true
                                     color: clInput
                                     radius: 8
                                     opacity: (checksumCombo.currentIndex > 0 && sendCard.width >= 165) ? 1 : 0
                                     visible: opacity > 0
                                     Behavior on Layout.preferredWidth { enabled: !windowState.restoring; NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                     Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                                     Column { anchors.centerIn: parent
                                     spacing: 2
                                     Text { text: "校验"
                                     color: appTheme.muted
                                     font.pixelSize: appTheme.uiPixels(9)
                                     visible: window.width > 750 }
                                     Text { text: checksumValue
                                     color: whiteText
                                     font.bold: true
                                     font.pixelSize: appTheme.uiPixels(13) } } }
                                    UiButton { id: sendBtn
                                     Layout.preferredWidth: Math.max(60, implicitWidth)
                                     Layout.minimumWidth: 60
                                     Layout.preferredHeight: 40
                                     Layout.alignment: Qt.AlignBottom
                                     text: "发送"
                                     hint: "Enter 发送 · Shift+Enter 换行"
                                     font.pixelSize: appTheme.uiPixels(12)
                                     font.weight: Font.DemiBold
                                     kind: "primary"
                                     onClicked: doSend()
                                     }
                                }
                            }
                        }
                    }
                }

            }

            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                Flickable {
                    id: sysInfoFlick
                    anchors.fill: parent
                    contentWidth: width
                    contentHeight: sysInfoColumn.implicitHeight + 48
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true
                    ScrollBar.vertical: SlimScrollBar { theme: appTheme }

                    ColumnLayout {
                        id: sysInfoColumn
                        y: 24
                        width: Math.min(parent.width - 48, 860)
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 16

                        // 应用信息卡片
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: appInfoContent.implicitHeight + 44
                            color: clCard
                            radius: 16
                            ColumnLayout {
                                id: appInfoContent
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 24
                                anchors.rightMargin: 24
                                spacing: 16

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 18

                                    Rectangle {
                                        Layout.preferredWidth: 58
                                        Layout.preferredHeight: 58
                                        radius: 15
                                        color: appTheme.block
                                        SerialLogo {
                                            anchors.centerIn: parent
                                            scale: 1.2
                                            strokeColor: window.whiteText
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        RowLayout {
                                            spacing: 10
                                            Text {
                                                text: "MySerial Gemini"
                                                color: whiteText
                                                font.weight: Font.DemiBold
                                                font.pixelSize: appTheme.uiPixels(20)
                                            }
                                            Rectangle {
                                                implicitWidth: versionLabel.implicitWidth + 16
                                                implicitHeight: versionLabel.implicitHeight + 6
                                                radius: height / 2
                                                color: appTheme.selection
                                                Text {
                                                    id: versionLabel
                                                    anchors.centerIn: parent
                                                    text: "v" + Qt.application.version
                                                    color: clHighlight
                                                    font.family: "Consolas"
                                                    font.weight: Font.DemiBold
                                                    font.pixelSize: appTheme.uiPixels(11)
                                                }
                                            }
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: "一款基于 Qt 6 开发的现代化串口调试助手，支持双模式显示、分组指令与智能校验。"
                                            color: clText
                                            font.pixelSize: appTheme.uiPixels(12.5)
                                            wrapMode: Text.Wrap
                                            lineHeight: 1.35
                                        }
                                    }
                                }
                            }
                        }

                        // 运行环境与技术支持（宽屏双栏等宽等高，窄屏自动单列堆叠）
                        GridLayout {
                            Layout.fillWidth: true
                            columns: sysInfoColumn.width < 640 ? 1 : 2
                            columnSpacing: 16
                            rowSpacing: 16

                            // 运行环境卡片
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.preferredWidth: 1
                                implicitHeight: envCardContent.implicitHeight + 40
                                color: clCard
                                radius: 16

                                ColumnLayout {
                                    id: envCardContent
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 20
                                    spacing: 12

                                    Text {
                                        text: "运行环境"
                                        color: whiteText
                                        font.weight: Font.DemiBold
                                        font.pixelSize: appTheme.uiPixels(14)
                                    }

                                    ListModel {
                                        id: envModel
                                        ListElement { k: "Qt Framework"; v: "6.11.0" }
                                        ListElement { k: "Compiler"; v: "MinGW 64-bit" }
                                        ListElement { k: "Platform"; v: "Windows 10/11" }
                                        ListElement { k: "Build Date"; v: "2026-04-21" }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 0

                                        Repeater {
                                            model: envModel
                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                spacing: 0

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    Layout.topMargin: 9
                                                    Layout.bottomMargin: 9
                                                    spacing: 12

                                                    Text {
                                                        text: model.k
                                                        color: appTheme.muted
                                                        font.pixelSize: appTheme.uiPixels(12)
                                                    }
                                                    Item { Layout.fillWidth: true }
                                                    Text {
                                                        text: model.v
                                                        color: whiteText
                                                        font.pixelSize: appTheme.uiPixels(12)
                                                        font.family: "Consolas"
                                                    }
                                                }

                                                Rectangle {
                                                    Layout.fillWidth: true
                                                    height: 1
                                                    color: clBorder
                                                    visible: index < envModel.count - 1
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // 技术支持卡片
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.preferredWidth: 1
                                implicitHeight: supportCardContent.implicitHeight + 40
                                color: clCard
                                radius: 16

                                ColumnLayout {
                                    id: supportCardContent
                                    anchors.fill: parent
                                    anchors.margins: 20
                                    spacing: 12

                                    Text {
                                        text: "技术支持"
                                        color: whiteText
                                        font.weight: Font.DemiBold
                                        font.pixelSize: appTheme.uiPixels(14)
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: "如果您在使用过程中遇到任何问题或有改进建议，欢迎通过邮件联系开发者。"
                                        color: clText
                                        font.pixelSize: appTheme.uiPixels(12)
                                        wrapMode: Text.Wrap
                                        lineHeight: 1.45
                                    }

                                    Item { Layout.fillHeight: true; Layout.minimumHeight: 8 }

                                    Rectangle {
                                        id: emailBox
                                        property bool copied: false
                                        Layout.fillWidth: true
                                        implicitHeight: Math.max(44, emailRow.implicitHeight + 16)
                                        radius: 12
                                        color: clInput

                                        Timer {
                                            id: emailCopiedTimer
                                            interval: 1600
                                            onTriggered: emailBox.copied = false
                                        }

                                        RowLayout {
                                            id: emailRow
                                            anchors.fill: parent
                                            anchors.leftMargin: 14
                                            anchors.rightMargin: 10
                                            spacing: 10

                                            Text {
                                                text: "\uE715"
                                                font.family: "Segoe Fluent Icons"
                                                font.pixelSize: 15
                                                color: appTheme.muted
                                            }
                                            Text {
                                                Layout.fillWidth: true
                                                text: "mmooka001@gmail.com"
                                                color: whiteText
                                                font.family: "Consolas"
                                                font.pixelSize: appTheme.uiPixels(12.5)
                                                elide: Text.ElideRight
                                            }
                                            UiButton {
                                                text: emailBox.copied ? "已复制" : "复制"
                                                kind: emailBox.copied ? "accent" : "tonal"
                                                Layout.preferredHeight: 28
                                                onClicked: {
                                                    serialManager.copyToClipboard("mmooka001@gmail.com")
                                                    emailBox.copied = true
                                                    emailCopiedTimer.restart()
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        Rectangle {
            id: deleteConfirmOverlay
             anchors.fill: parent
             z: 5000
             visible: false
             color: Qt.rgba(0, 0, 0, 0.7)
            Rectangle {
                width: 320
                 height: 180
                 radius: 12
                 anchors.centerIn: parent
                 color: clCard
                 border.color: clSurfaceLine
                 border.width: 1
                ColumnLayout {
                    anchors.fill: parent
                     anchors.margins: 25
                     spacing: 20
                    Text { text: "确定要执行删除吗？"
                     color: whiteText
                     font.bold: true
                     font.pixelSize: appTheme.uiPixels(16)
                     Layout.alignment: Qt.AlignHCenter }
                    Text { text: "操作后数据将无法恢复"
                     color: appTheme.muted
                     font.pixelSize: appTheme.uiPixels(12)
                     Layout.alignment: Qt.AlignHCenter }
                    RowLayout {
                        spacing: 15
                        Layout.fillWidth: true
                        UiButton {
                            text: "取消"
                            kind: "tonal"
                            Layout.fillWidth: true
                            Layout.preferredHeight: 38
                            onClicked: { deleteConfirmOverlay.visible = false } 
                        }
                        UiButton {
                            text: "确定删除"
                            kind: "danger"
                            selected: true
                            Layout.fillWidth: true
                            Layout.preferredHeight: 38
                            onClicked: { 
                                if (deleteType === "group") { commandStore.deleteGroup(targetGroupIdx) } 
                                else if (deleteType === "command") { commandStore.deleteCommand(targetGroupIdx, targetCmdIdx) } 
                                deleteConfirmOverlay.visible = false 
                            } 
                        }
                    }
                }
            }
        }

        // FileDialogs for import/export
        FileDialog {
            id: importFileDialog
            title: "导入指令预设"
            nameFilters: ["JSON files (*.json)", "All files (*)"]
            fileMode: FileDialog.OpenFile
            onAccepted: {
                window.prepareCommandLibraryChange()
                commandStore.importFromFile(selectedFile.toString())
            }
        }
        FileDialog {
            id: exportFileDialog
            title: "导出指令预设"
            nameFilters: ["JSON files (*.json)", "All files (*)"]
            fileMode: FileDialog.SaveFile
            onAccepted: {
                window.flushCommandEdits()
                commandStore.exportToFile(selectedFile.toString())
            }
        }

        Dialog {
            id: commandDiscardDialog
            property bool closingWindow: false
            parent: Overlay.overlay
            x: (parent.width - width) / 2 + discardGlass.offsetX
            y: (parent.height - height) / 2 + discardGlass.offsetY + discardGlass.slideOffset
            margins: 8
            width: Math.min(360, window.width - 40)
            padding: 18
            modal: true
            focus: true
            closePolicy: Popup.CloseOnEscape
            enter: appTheme.popupMotion ? discardGlass.enterMotion : null
            exit: appTheme.popupMotion ? discardGlass.exitMotion : null
            background: GlassPopupSurface {
                id: discardGlass
                popup: commandDiscardDialog
                backdrop: rootRect
                tint: appTheme.raised
                dark: appTheme.dark
                alert: true
                dragHeight: commandDiscardDialog.topPadding + appTheme.uiPixels(18)
                slideDistance: 14
            }
            contentItem: ColumnLayout {
                spacing: 14
                Text {
                    Layout.fillWidth: true
                    text: "当前指令尚未保存"
                    color: appTheme.text
                    font.pixelSize: appTheme.uiPixels(15)
                    font.weight: Font.DemiBold
                }
                Text {
                    Layout.fillWidth: true
                    text: commandDiscardDialog.closingWindow
                        ? "关闭会丢失未保存的修改。可先取消，再导出指令备份。"
                        : "重新读取将放弃未保存的修改，使用目录中的文件。可先取消，再导出指令备份。"
                    color: appTheme.secondary
                    font.pixelSize: appTheme.uiPixels(12)
                    wrapMode: Text.Wrap
                }
                RowLayout {
                    Layout.fillWidth: true
                    UiButton {
                        text: "取消"
                        kind: "tonal"
                        Layout.fillWidth: true
                        onClicked: commandDiscardDialog.close()
                    }
                    UiButton {
                        text: commandDiscardDialog.closingWindow ? "放弃并关闭" : "放弃并刷新"
                        kind: "danger"
                        Layout.fillWidth: true
                        onClicked: {
                            commandDiscardDialog.close()
                            if (commandDiscardDialog.closingWindow) {
                                window.discardCommandEditsOnClose = true
                                window.close()
                            } else commandStore.refreshFiles(true)
                        }
                    }
                }
            }
        }

        Rectangle {
            id: statusBar
            width: parent.width
            height: Math.max(28, appTheme.uiPixels(23))
            color: "transparent"
            anchors.bottom: parent.bottom
            z: 100

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 15 + leftRailWidth
                anchors.rightMargin: 24
                spacing: 15

                RowLayout {
                    spacing: 8
                    Rectangle {
                        width: 8
                        height: 8
                        radius: 4
                        color: serialManager.isOpen ? appTheme.success : appTheme.muted
                    }
                    Text {
                        text: serialManager.isOpen ? "已连接" : "未连接"
                        color: clText
                        font.pixelSize: appTheme.uiPixels(11)
                    }
                }

                Text {
                    objectName: "selectedBytesStatus"
                    text: "选区 " + window.selectedBytes + " B"
                    visible: window.hasByteSelection
                    color: clHighlight
                    font.pixelSize: appTheme.uiPixels(10)
                    font.family: "Consolas"
                }

                // RX/TX counters
                RowLayout {
                    spacing: 12
                    Text {
                        text: "▼ RX: " + recordStore.rxCount + " B"
                        color: clText
                        font.pixelSize: appTheme.uiPixels(10)
                        font.family: "Consolas"
                    }
                    Text {
                        text: "▲ TX: " + recordStore.txCount + " B"
                        color: clText
                        font.pixelSize: appTheme.uiPixels(10)
                        font.family: "Consolas"
                    }
                }

                Item { Layout.fillWidth: true }

                // Record count + Export
                RowLayout {
                    spacing: 8
                    Text {
                        text: "记录 " + recordStore.recordCount
                        color: clText
                        font.pixelSize: appTheme.uiPixels(10)
                        opacity: 0.7
                    }
                    Rectangle {
                        width: Math.max(42, appTheme.uiPixels(32)); height: Math.max(20, appTheme.uiPixels(17)); radius: 4
                        color: exportMouse.containsMouse ? clInput : "transparent"
                        Text {
                            text: "导出"
                            anchors.centerIn: parent
                            color: clText
                            font.pixelSize: appTheme.uiPixels(10)
                        }
                        MouseArea {
                            id: exportMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: {
                                exportRecordDialog.currentFile = defaultExportFileUrl(recordExportFileName())
                                exportRecordDialog.open()
                            }
                        }
                    }
                }

                Text {
                    text: "行尾 " + window.lineEndings[settingsStore.lineEndingMode]
                          + (inputSender.mode !== 0 && settingsStore.lineEndingMode ? "（仅 TXT）" : "")
                          + "  ·  " + settingsStore.dataEncoding
                    color: clText
                    font.pixelSize: appTheme.uiPixels(10)
                }
            }
        }

        // Export record dialog
        FileDialog {
            id: exportRecordDialog
            title: "导出通信记录"
            nameFilters: ["CSV files (*.csv)", "All files (*)"]
            fileMode: FileDialog.SaveFile
            onAccepted: recordStore.exportRecords(selectedFile.toString())
        }

    }

    // Resize handles (outside rootRect so clip doesn't cut them)
    MouseArea { enabled: !window.edgeToEdge; z: 1000; width: 8
     anchors.left: parent.left
     anchors.top: parent.top
     anchors.bottom: parent.bottom
     cursorShape: Qt.SizeHorCursor
     onPressed: { window.startSystemResize(Qt.LeftEdge) } }
    MouseArea { enabled: !window.edgeToEdge; z: 1000; width: 8
     anchors.right: parent.right
     anchors.top: parent.top
     anchors.bottom: parent.bottom
     cursorShape: Qt.SizeHorCursor
     onPressed: { window.startSystemResize(Qt.RightEdge) } }
    MouseArea { enabled: !window.edgeToEdge; z: 1000; height: 8
     anchors.top: parent.top
     anchors.left: parent.left
     anchors.right: parent.right
     cursorShape: Qt.SizeVerCursor
     onPressed: { window.startSystemResize(Qt.TopEdge) } }
    MouseArea { enabled: !window.edgeToEdge; z: 1000; height: 8
     anchors.bottom: parent.bottom
     anchors.left: parent.left
     anchors.right: parent.right
     cursorShape: Qt.SizeVerCursor
     onPressed: { window.startSystemResize(Qt.BottomEdge) } }
    MouseArea { enabled: !window.edgeToEdge; z: 1000; width: 16
     height: 16
     anchors.left: parent.left
     anchors.top: parent.top
     cursorShape: Qt.SizeFDiagCursor
     onPressed: { window.startSystemResize(Qt.TopEdge | Qt.LeftEdge) } }
    MouseArea { enabled: !window.edgeToEdge; z: 1000; width: 16
     height: 16
     anchors.right: parent.right
     anchors.top: parent.top
     cursorShape: Qt.SizeBDiagCursor
     onPressed: { window.startSystemResize(Qt.TopEdge | Qt.RightEdge) } }
    MouseArea { enabled: !window.edgeToEdge; z: 1000; width: 16
     height: 16
     anchors.left: parent.left
     anchors.bottom: parent.bottom
     cursorShape: Qt.SizeBDiagCursor
     onPressed: { window.startSystemResize(Qt.BottomEdge | Qt.LeftEdge) } }
    MouseArea { enabled: !window.edgeToEdge; z: 1000; width: 16
     height: 16
     anchors.right: parent.right
     anchors.bottom: parent.bottom
     cursorShape: Qt.SizeFDiagCursor
     onPressed: { window.startSystemResize(Qt.BottomEdge | Qt.RightEdge) } }

    Connections {
        target: serialManager
        function onIsOpenChanged() {
            if (!serialManager.isOpen) {
                loopSending = false
                loopIndex = -1
                loopTimer.stop()
            }
        }
        function onSendingStalled(error) {
            inputSender.running = false
            loopSending = false
            loopIndex = -1
            loopTimer.stop()
            inputSender.notice = error
        }
        function onDataReceived(ascii, hex, isSent, isHex, timestampMs, encoding) {
            window.appendTerminalRow(ascii, hex, isSent, isSent ? isHex : globalRxHex, timestampMs, encoding)
        }
        function onErrorOccurred(error) {
            window.appendTerminalRow("错误: " + error, "", false, false, 0, settingsStore.dataEncoding)
        }
    }

    function followTerminal() {
        if (autoScroll && sidePanel !== 4) terminalView.positionViewAtEnd()
    }

    // Sync line ending mode from settingsStore to serialManager
    Connections {
        target: settingsStore
        function onLineEndingModeChanged() {
            serialManager.lineEndingMode = settingsStore.lineEndingMode
        }
    }

    // Initialize line ending mode on startup
    Component.onCompleted: {
        layoutReady = true
        acrylic.enable(window)
        updateAcrylicTint()
        serialManager.lineEndingMode = settingsStore.lineEndingMode
        updateReceivePackets()
        startupPortRefreshTimer.start()
        windowState.initialize()
    }

    Loader {
        active: themePopup.visible
        sourceComponent: PopupInputGuard {
            popup: themePopup
            ownerItem: themeBtn
        }
    }
    Popup {
        id: themePopup
        objectName: "themeAppearancePopup"
        parent: window.contentItem
        readonly property real anchorY: rootRect.y + titleBar.height + 2
        x: Math.max(8, window.width - width - 145) + themeGlass.offsetX
        y: anchorY + themeGlass.offsetY + themeGlass.slideOffset
        width: 312
        implicitHeight: Math.min(themeColumn.implicitHeight + 24, window.height - anchorY - 12)
        margins: 8
        padding: 12
        modal: false
        focus: true
        closePolicy: Popup.CloseOnEscape
        transformOrigin: Item.TopRight
        enter: appTheme.popupMotion ? themeGlass.enterMotion : null
        exit: appTheme.popupMotion ? themeGlass.exitMotion : null
        background: GlassPopupSurface {
            id: themeGlass
            popup: themePopup
            backdrop: rootRect
            tint: appTheme.raised
            dark: appTheme.dark
            dragHeight: themePopup.topPadding + appTheme.uiPixels(18)
        }
        contentItem: Flickable {
            contentHeight: themeColumn.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollIndicator.vertical: ScrollIndicator { }
            ColumnLayout {
                id: themeColumn
                width: parent.width
                spacing: 10
                Text { text: "外观"; color: whiteText; font.pixelSize: appTheme.uiPixels(14); font.weight: Font.DemiBold }
                ModeSwitch {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 32
                    model: ["深色", "浅色", "系统"]
                    currentIndex: settingsStore.appearanceMode
                    onActivated: (index) => settingsStore.appearanceMode = index
                }
                RowLayout {
                    Layout.fillWidth: true
                    Text {
                        Layout.fillWidth: true
                        text: "弹窗滑入滑出"
                        color: appTheme.secondary
                        font.pixelSize: appTheme.uiPixels(11)
                    }
                    ModeSwitch {
                        objectName: "popupMotionSwitch"
                        Layout.preferredWidth: appTheme.uiPixels(88)
                        Layout.preferredHeight: appTheme.uiPixels(28)
                        model: ["关", "开"]
                        currentIndex: appTheme.popupMotion ? 1 : 0
                        onActivated: (index) => appTheme.popupMotion = index === 1
                    }
                }
                Text { text: "配色风格"; color: appTheme.secondary; font.pixelSize: appTheme.uiPixels(11) }
                ModeSwitch {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 30
                    model: appTheme.styleNames
                    currentIndex: settingsStore.colorStyle
                    onActivated: (index) => settingsStore.colorStyle = index
                }
                Text { text: "预设强调色"; color: appTheme.secondary; font.pixelSize: appTheme.uiPixels(11) }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Repeater {
                        model: themeNames
                        delegate: Button {
                            id: preset
                            required property int index
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            padding: 0
                            hoverEnabled: true
                            Accessible.name: String(modelData)
                            HintBubble {
                                theme: appTheme
                                visible: preset.hovered
                                text: String(preset.modelData)
                            }
                            background: Rectangle { radius: 9; color: preset.hovered ? appTheme.hover : "transparent" }
                            contentItem: Item {
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: 24; height: 24; radius: 8
                                    color: appTheme.seeds[preset.index]
                                    Text {
                                        anchors.centerIn: parent
                                        text: "\uE73E"
                                        font.family: "Segoe Fluent Icons"
                                        font.pixelSize: 11
                                        color: "#151920"
                                        visible: !settingsStore.useCustomAccent && window.themeMode === preset.index
                                    }
                                }
                            }
                            onClicked: {
                                settingsStore.themeMode = index
                                settingsStore.useCustomAccent = false
                            }
                        }
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    Text { text: "自定义强调色"; color: appTheme.secondary; font.pixelSize: appTheme.uiPixels(11); Layout.fillWidth: true }
                    UiButton {
                        text: settingsStore.useCustomAccent ? "恢复预设" : "使用自定义"
                        Layout.preferredHeight: 24
                        onClicked: settingsStore.useCustomAccent = !settingsStore.useCustomAccent
                    }
                }
                AccentColorPicker {
                    id: accentPicker
                    Layout.fillWidth: true
                    Layout.preferredHeight: implicitHeight
                    theme: appTheme
                    selectedColor: appTheme.seed
                    onColorEdited: (color) => {
                        settingsStore.customAccent = color.toString()
                        settingsStore.useCustomAccent = true
                    }
                }
                Text {
                    Layout.fillWidth: true
                    text: settingsStore.colorStyle === 3 ? "单色风格保留灰阶，其他风格会显示强调色。" : "拖动色谱，或输入 HEX 后回车。"
                    color: appTheme.muted
                    font.pixelSize: appTheme.uiPixels(10)
                    wrapMode: Text.Wrap
                }
            }
        }
    }
}
