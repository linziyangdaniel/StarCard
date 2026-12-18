# 星选 StarCard 3.2.1

适用于 iOS 和 iPadOS 17.0 或更高版本。原工程和测试样片说明见 [README.txt](StarCard/README.txt)。

## 生成未签名 IPA

将本目录（含隐藏的 `.github/workflows/unsigned.yml`）推送到私有仓库的 main 分支。打开 Actions → Build StarCard unsigned IPA，选择成功的运行记录，在 Artifacts 中直接下载 `StarCard.ipa`，无需解压。构建产物保留 14 天，也可以用 Run workflow 再次生成。私有仓库使用 GitHub 的 macOS 构建额度。

在装有 Xcode 16 或更高版本及 iOS SDK 的 Mac 上，也可以进入 StarCard 子目录后运行 `bash build-ipa.sh`，输出为 `dist/StarCard.ipa`。

脚本使用 Xcode 的 Swift 编译器编译 arm64 真机版本，保留 app.starcard.localpicker 和照片添加权限。IPA 从 StarCard/Assets.xcassets 编译浅色和深色选片导出图标，并校验 iPhone 和 iPad 的图标配置。工作流会对解包副本做临时签名和验签测试，上传的 IPA 保持未签名。请先保存到「文件」，再从签名工具导入本地文件。私有仓库的下载链接需要登录 GitHub，直接粘贴到签名工具中可能下载到登录页。

**请先用样片测试。** 评分和同步会直接改写所选目录中的原文件，可能同时改写配对的 RAW 和 JPG，没有自动备份或撤销功能。
