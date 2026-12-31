# 第三方组件

- [Flutter](https://github.com/flutter/flutter) 和 Dart 依赖见 [pubspec.yaml](app/pubspec.yaml) 及 [pubspec.lock](app/pubspec.lock)。Flutter 生成的工程模板及其原始资源保留上游许可。
- Android 离线文字识别使用 [Tesseract4Android 4.9.0](https://github.com/adaptech-cz/Tesseract4Android) 和 [tessdata_fast](https://github.com/tesseract-ocr/tessdata_fast) 的简体中文模型。上游组件及模型由 [准备脚本](scripts/prepare-ocr.ps1) 单独获取，模型附带 Apache License 2.0 文本。原生依赖包括 Tesseract、Leptonica、JPEG 和 PNG 库。
- 网页原型的测试工具使用 [Playwright](https://github.com/microsoft/playwright)。开发依赖版本见 [package-lock.json](scripts/package-lock.json)。

仓库的 MIT 许可只覆盖项目自有代码。构建或分发安装包时请保留对应组件的许可和版权声明。
