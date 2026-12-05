import QtQuick

QtObject {
    id: sender
    required property var backend
    property string inputText: ""
    property bool hexMode: true
    property bool joinMode: false
    readonly property int mode: joinMode ? 2 : hexMode ? 1 : 0
    property int checksumType: 0
    property int interval: 500
    property bool running: false
    property string notice: ""
    readonly property int livePreviewLimit: 8192
    readonly property bool previewPending: previewTimer.running
    readonly property string encoding: backend.dataEncoding
    readonly property var inputPreview: previewPending ? ({valid: true}) : parseInput()
    readonly property string inputError: inputText.length > 0 && !inputPreview.valid ? inputPreview.error : ""
    readonly property string conversionNotice: "引号内文字按 " + encoding + " 编码发送"
    readonly property bool needsConversion: hexMode && inputPreview.valid && !!inputPreview.containsText
    onInputTextChanged: {
        notice = ""
        if (inputText.length > livePreviewLimit) previewTimer.restart()
        else previewTimer.stop()
    }
    onEncodingChanged: notice = ""
    onModeChanged: notice = ""

    property Timer previewTimer: Timer { interval: 180 }

    function setMode(index: int) {
        joinMode = index === 2
        hexMode = index === 1
    }
    function parseInput(): var {
        if (joinMode) return backend.prepareConcatenatedInput(inputText, encoding, checksumType)
        if (hexMode) return backend.prepareHexInput(inputText, false)
        return {valid: true}
    }
    function validate(parsed): bool {
        if (!backend.isOpen) { notice = "请先连接串口。"; return false }
        if (!inputText.length) { notice = "请输入要发送的内容。"; return false }
        if (!parsed.valid) { notice = parsed.error; return false }
        notice = ""
        return true
    }
    function sendOnce(): bool {
        if (!backend.isOpen || !inputText.length) return validate(inputPreview)
        const parsed = previewPending ? parseInput() : inputPreview
        if (!validate(parsed)) return false
        if (joinMode) return backend.sendConcatenated(inputText, checksumType)
        const accepted = checksumType > 0 ? backend.sendDataWithChecksum(inputText, hexMode, checksumType)
                                          : backend.sendData(inputText, hexMode)
        return accepted !== false
    }
    function sendPreset(payload: string, presetHex: bool): bool {
        if (!backend.isOpen) { notice = "请先连接串口。"; return false }
        if (!payload.length) { notice = "指令内容为空，请先填写。"; return false }
        notice = ""
        var hex = presetHex || hexMode
        if (presetHex) {
            var parsed = backend.prepareHexInput(payload)
            if (!parsed.valid) { notice = parsed.error; return false }
            if (parsed.containsText) notice = conversionNotice
            payload = parsed.hex
        } else if (hex) {
            payload = backend.textToHex(payload)
            notice = "TXT 指令已按" + encoding + "编码转换为 HEX 发送"
        }
        return backend.sendData(payload, hex) !== false
    }
    function toggleRepeat() {
        if (running) { running = false; return }
        if (!backend.isOpen || !inputText.length) { validate(inputPreview); return }
        const parsed = previewPending ? parseInput() : inputPreview
        if (!validate(parsed)) return
        running = true
    }
    property Timer repeatTimer: Timer {
        interval: sender.interval
        repeat: true
        running: sender.running
        onTriggered: if (!sender.sendOnce()) sender.running = false
    }
    property Connections connectionWatcher: Connections {
        target: sender.backend
        function onIsOpenChanged() {
            if (!sender.backend.isOpen) sender.running = false
            else sender.notice = ""
        }
    }
}
