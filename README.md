# Gemini Serial

![Qt 6](https://img.shields.io/badge/Qt-6-41CD52?logo=qt&logoColor=white)
![C++17](https://img.shields.io/badge/C%2B%2B-17-00599C?logo=cplusplus)
![Platform](https://img.shields.io/badge/platform-Windows-0078D4?logo=windows)
![License](https://img.shields.io/badge/release-GPLv3-blue)

Gemini Serial 是一款使用 **Qt 6、QML 和 C++17** 开发的现代化串口调试助手。它面向嵌入式开发、硬件联调、协议测试和串口设备维护，提供清晰的收发终端、HEX/TXT 模式、校验计算、指令预设、循环发送、记录导出及明暗主题。

> 当前版本以 Windows 为主要运行平台，源码可使用 Qt Creator 或 CMake 构建。

## 界面预览

### 最大化布局

![Gemini Serial v0.2.1 最大化布局](docs/images/gemini-serial-v0.2.1-maximized.png)

### 窗口布局

![Gemini Serial v0.2.1 窗口布局](docs/images/gemini-serial-v0.2.1-windowed.png)

## 功能亮点

- 完整串口参数配置：端口、波特率、数据位、停止位、校验位和流控制
- TXT、HEX 收发模式及双格式数据显示
- BCC、SUM8、CRC16 Modbus 等校验方式
- 指令分组、搜索、编辑、导入与导出
- 软件旁的 Commands 指令文件库，支持文件切换、刷新、新建和打开目录
- 多指令循环发送和可配置发送间隔
- 自动发送、时间显示和收发字节统计
- 通信记录清空与 CSV 导出
- 明暗主题切换、窗口置顶和 Windows 原生窗口吸附
- 响应式界面，在不同窗口宽度下自动收纳发送工具栏
- 指令与界面设置持久化保存
- 统一模块布局、液态玻璃导航选框及按下拖动切换
- 深色、浅色、跟随系统，以及配色风格、色谱和 HEX 自定义强调色
- 可拖选复制的终端消息、指令长按排序和右键操作菜单
- 文件夹长按排序时自动收起指令，完成或取消后恢复展开状态
- 终端与指令列表的细滚动条，以及收发模式、窗口状态等偏好记忆

## 技术栈

- Qt 6: Core、Gui、Quick、Qml、SerialPort、QuickDialogs2、ShaderTools
- QML / Qt Quick Controls 2
- C++17
- CMake 3.16+

## 快速开始

### 下载发布版

不需要本地安装 Qt。前往 [GitHub Releases](https://github.com/mmooka001/Serial_Gemini/releases) 下载 Windows x64 ZIP，解压后运行 `GeminiSerial.exe`。

### 环境要求

使用 Qt 6.11 构建时，Windows x64 的支持范围从 Windows 10 1809 开始。原生磨砂不可用时会自动使用实色背景，缺少 Segoe Fluent Icons 时会改用 Segoe MDL2 Assets。遇到显卡或驱动渲染问题时，可用 `GeminiSerial.exe --software-rendering` 启动，此模式下玻璃控件使用圆角实色材质。

1. 安装 Qt 6，并选择对应编译器套件，例如 MinGW 64-bit。
2. 确保已安装 CMake 3.16 或更高版本。
3. 推荐使用 Qt Creator 直接打开项目根目录的 `CMakeLists.txt`。

### Qt Creator

1. 克隆仓库：

   ```bash
   git clone https://github.com/mmooka001/Serial_Gemini.git
   cd Serial_Gemini
   ```

2. 使用 Qt Creator 打开 `CMakeLists.txt`。
3. 选择包含 Qt SerialPort、QuickDialogs2 与 ShaderTools 的 Qt 6 Kit（ShaderTools 用于编译液态玻璃着色器）。
4. 配置、构建并运行 `MySerial_Gemini`。

### CMake 命令行

```bash
cmake -S . -B build -DCMAKE_PREFIX_PATH=/path/to/Qt/6.x/compiler
cmake --build build --parallel
```

Windows 下生成的程序通常位于：

```text
build/MySerial_Gemini.exe
```

## 使用说明

### 终端与比对

- **Enter** 发送，**Shift+Enter** 换行。状态栏显示当前行尾、编码和框选字节数。TXT 选区按对应编码计算，HEX 选区按覆盖的字节计算。
- 在设置中选择接收分包方式并调整内容字号。按时间从首字节起计时，满 64 KiB 提前显示。按字节在达到指定大小时立即显示，在接收空闲时显示余包。
- 手动发送框和指令栏各有独立循环间隔，范围为 1–3,600,000 ms。实际发送间隔受界面定时器、串口波特率和流控影响。发生写入超时或队列满时，循环会停止并提示。
- 左侧「比对」有 A、B 两个可滚动的文本输入区。右侧保留完整的 A 原文，红色标记删改内容，绿色在下一行显示 B 的差异。右侧滚动条旁的红绿刻度标出差异在全文中的位置。

### 指令文件库

指令保存在可执行文件旁的 `Commands` 目录，每个 JSON 是一份独立指令库。指令面板搜索框上方可切换文件，旁边依次为新建、刷新、打开目录；选择过的文件会在下次启动时恢复。

- 导入会先校验格式，再复制到 `Commands` 并打开；同名文件自动增加序号，原文件不会被覆盖。直接导入本目录已有 JSON 时只打开文件。
- 编辑会自动保存到当前文件；切换、刷新和导入前会提交正在编辑的文字，并停止指令循环、清空勾选。
- 首次运行会将旧版 AppData 中的 `commands.json` 复制为 `旧版指令.json`，保留旧文件。新用户会创建空的 `默认指令.json`。
- 可以直接在文件管理器中添加或修改 JSON，然后点击刷新。格式错误时保留当前内容并显示原因。
- 如果当前文件被外部修改、删除或不可写，自动保存会停止，未保存编辑保留在内存中，并以文件名后的 `*` 标记。可先导出备份，再刷新读取外部版本；放弃未保存修改和关闭程序前会再次确认。
- 请将软件放在可写入的目录。升级或移动软件时一并保留 `Commands` 文件夹；界面偏好仍使用系统应用数据目录。

JSON 沿用原有分组格式，`isHex` 可省略（默认为 TXT）：

```json
[
  {
    "name": "设备初始化",
    "commands": [
      { "name": "查询", "payload": "AT", "isHex": false },
      { "name": "帧头", "payload": "AA 55", "isHex": true }
    ]
  }
]
```

1. 在左侧选择串口并配置通信参数。
2. 点击“建立串口连接”。
3. 在底部选择 TXT、HEX 或 JOIN 发送模式，输入数据后发送。
4. 在左侧切换到指令预设库，保存常用命令并按列表顺序循环发送已勾选指令；发送框拥有独立的循环开关和间隔。
5. 在底部状态栏查看 RX/TX 字节统计，按需导出通信记录。

HEX 输入支持空格分隔格式，例如：

```text
01 03 00 00 00 02
```

HEX 模式支持英文或中文双引号。`01 "AT" 0D` 会发送 `01 41 54 0D`，编辑框保留原文并高亮引号内的文字段。文字按当前编码发送，支持 `\n`、`\r`、`\t`、`\"` 和 `\\` 转义。

JOIN 支持用 `<<` 拼接字符串、字符和数字，也可以编写简单 C++ 语句。可直接写语句，也可放进 `int main()`。

```cpp
uint16_t id = 250;
for (int i = 0; i < 5; ++i) {
    ++id;
}
std::cout << "ID=" << std::uppercase << std::hex
          << std::setfill('0') << std::setw(4) << id << std::endl;
```

这段输入发送 `ID=00FF` 加一个 LF。JOIN 内置 `<stdint.h>`、`<cstdint>`、`<iostream>`、`<iomanip>` 和 `<string>` 中用到的部分类型和操作，支持变量、算术、位运算、比较、`if/else`、`for` 和 `while`。向 `cout` 插入 `uint8_t` 会直接输出一个字节，可用 `static_cast<unsigned>(value)` 输出数字文本。输出汇总成一帧，行尾由输入决定，校验按当前选项追加。代码通过内置解释器执行，执行步数上限为 20,000，输出上限为 1 MiB。

终端时间戳取自 C++ 收发回调，精确显示到毫秒，并与导出记录共用同一时刻。接收时间表示软件收到这一批数据的时间，受系统调度与驱动缓冲影响，不表示每个字节在串口线上到达的硬件时间。

## 项目结构

```text
.
├── Main.qml             # 主界面与交互逻辑
├── main.cpp             # 应用入口及 QML 后端注册
├── SerialManager.*      # 串口连接、收发与窗口辅助功能
├── CommandStore.h       # 指令分组及持久化
├── ChecksumHelper.h     # 校验计算
├── RecordStore.h        # 通信记录与统计
├── SettingsStore.h      # 应用设置持久化
├── tests/               # 回归检查
└── CMakeLists.txt       # Qt/CMake 构建配置
```

## 数据存储

指令文件与界面设置分别保存：

- 软件旁 `Commands/*.json`：各份指令文件，编辑直接写回当前文件
- `QSettings`：界面与通信相关设置，保存在系统标准设置位置
- 旧版 AppData 的 `commands.json` 仅用于首次迁移，原文件保留

## 测试

运行发送工具栏响应式布局回归检查：

```powershell
powershell -ExecutionPolicy Bypass -File .\tests\send_toolbar_layout_test.ps1
```

## Windows 发布包

使用已安装的 Qt 6 MinGW 工具链生成独立运行的便携 ZIP：

```powershell
./scripts/package-windows.ps1 -QtRoot D:/Qt/6.11.0/mingw_64 -CompilerBin D:/Qt/Tools/mingw1310_64/bin -NinjaExecutable E:/DevTools/ninja-win/ninja.exe
```

脚本构建 Release、部署 Qt 与编译器运行库，输出 ZIP 和 SHA-256 校验文件到 `release_artifacts/`。包内不包含源码、测试、日志或个人指令数据。最新发布说明见 [v0.7.1 更新记录](docs/RELEASE_NOTES_v0.7.1.md)。

## 参与贡献

欢迎提交 Issue 或 Pull Request。提交前请确保：

- 项目能够完成全新 CMake 配置与构建
- 不提交 `build/`、部署 DLL、IDE 用户配置和本地日志
- 用户可见行为变更附带必要说明或测试

## 许可证

含 Prism UI 液态玻璃移植的版本整体按 [GPLv3](licenses/prism_ui/LICENSE) 分发。Gemini Serial 原有源码继续按 [MIT](LICENSE) 提供。上游来源和 Flutter 许可见 [第三方声明](licenses/prism_ui/NOTICE.md)。

## 联系方式

- GitHub: [@mmooka001](https://github.com/mmooka001)
- Email: mmooka001@gmail.com

