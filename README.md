# 小药助手

<img align="right" src="docs/prototype-home.png" alt="小药助手今日页网页原型，使用示例数据" width="230">

一款给自己和家人用的离线用药记录工具。打开「今日」可以查看待确认的用药、上次实际服用时间和库存预警。无需注册账号，Android 版不依赖 Google Play 服务。

> 当前为个人内测项目。系统限制、重启和省电策略都可能影响通知。请保留其他提醒方式。录入药名、时间和用量时请自行核对。应用不提供用药建议。

## 可以做什么

- **计划与记录**　按需登记或设置日期、服停周期、阶段用量及餐前后提醒，登记部分服用、跳过、延后和补录。相同时间的项目可勾选后一起登记。
- **家庭药箱**　管理批次、位置、有效期和购药费用。按计划估算首次库存不足的日期，多位成员可共用库存或按原入库批次拆分。
- **资料与隐私**　Android 版支持离线中文文字识别、图片与 PDF 说明书、应用锁、加密备份、Excel 和 PDF 报告。OCR 结果须人工核对。
- **界面**　薄荷晨光、纯净白、森屿三套主题，支持深色、大字和简化的长辈模式。

配图来自使用虚构数据的网页原型。手机应用的实际布局与原型有差异。

[开发进度与已知限制](docs/开发进度.md) · [小米手机测试说明](docs/小米测试说明.md) · [需求清单](docs/功能清单.md) · [测试用例](docs/测试验收清单.md)

<br clear="right">

## 从源码运行 Android

本项目在 Windows、Flutter 3.50.4、JDK 21、Android SDK 36 和 PowerShell 7 上开发，构建目标为 Android ARM64。先安装相应开发工具，并使用 `flutter doctor` 检查 Android 工具链。首次准备依赖需要网络。

```powershell
git clone https://github.com/zza123/xiaoyao.git
cd xiaoyao
pwsh -File scripts/prepare-ocr.ps1
cd app
flutter pub get
dart analyze
flutter test
flutter build apk --release --target-platform android-arm64
```

OCR 脚本从上游获取 Tesseract4Android 和简体中文模型，并核对 SHA-256。安装包在 `app/build/app/outputs/flutter-apk/` 下。本仓库使用开发机上的测试签名。不同开发机自行构建的安装包通常不能直接覆盖彼此，切换前请先导出加密备份。不要把密钥或个人健康数据提交到仓库。

[Flutter 工程](app/) 包含 Android 和 iOS 源码。iOS 尚未在 Xcode 编译，部分功能仅实现在 Android 端。仓库不分发个人测试密钥或用药数据。

## 其他入口

- 打开 [网页原型](prototype/index.html) 可预览界面，原型使用模拟数据，不会发送系统通知。安装 Node.js 和 Edge 后，可在 `scripts` 下运行 `npm ci` 和 `node test.cjs`。
- [产品需求](docs/产品需求文档.md)、[技术架构](docs/技术架构.md)、[数据设计](docs/数据库设计.md) 和 [界面规范](docs/UI设计规范.md) 包含规划中的能力，实际交付范围见开发进度。
- `scripts/build-android.ps1` 和 `scripts/verify-android.ps1` 适用于预置了本地工具目录的开发环境。新环境请使用上面的标准 Flutter 命令。

## 许可证

项目自有代码按 [MIT 许可证](LICENSE) 发布。第三方组件和模型遵循各自的许可证，详见 [依赖说明](THIRD_PARTY.md)。反馈问题时请使用虚构数据，不要上传真实药品记录、备份文件或可识别个人身份的截图。

