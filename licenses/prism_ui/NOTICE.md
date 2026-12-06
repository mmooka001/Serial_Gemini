# Prism UI 液态玻璃移植

Gemini Serial v0.7.1 的玻璃效果移植自 FlClash v0.9.5 使用的 [Prism UI](https://github.com/chen08209/prism_ui/tree/cae9a43572bddb9b20b9350ef7fde3f434a758c7)。

- 2026-12-06，Gemini Serial 将上游着色器适配到 Qt 6 ShaderEffect，并调整其纹理采样和窗口透明背景的混合。移植也采用了上游的玻璃参数、圆角计算和导航动效。
- Prism UI 按 [GNU GPL v3](LICENSE) 提供。包含此移植的 Gemini Serial 发行版整体按 GPLv3 分发，不附带担保。Gemini Serial 原有代码的 MIT 声明随发行版提供。
- Prism UI 的超椭圆计算源自 Flutter Impeller。其版权声明和 BSD 条款见 [Flutter 许可证](FLUTTER-LICENSE)。
