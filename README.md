# 星选 StarCard 3.3.1

适用于 iOS 和 iPadOS 17.0 或更高版本。原工程和测试样片说明见 [README.txt](StarCard/README.txt)。

## 拷贝照片

勾选照片，点「存到文件夹」并选择来源目录之外的目标文件夹。在「拷贝选项」中预览文件名后点「开始拷贝」。照片直接放入目标文件夹，不保留来源路径。重名时自动添加 _2、_3 等后缀。

开启「批量重命名」可设置前缀、起始编号和最少位数。例如前缀为 旅行_、从 1 开始、4 位时，会生成 旅行_0001.JPG 和 旅行_0001.DNG。同一配对共用编号，遇到已占用的名称会跳过该编号。只有副本会改名。

## 生成未签名 IPA

将本目录（含隐藏的 `.github/workflows/unsigned.yml`）推送到私有仓库的 main 分支。打开 Actions → Build StarCard unsigned IPA，选择成功的运行记录，在 Artifacts 中直接下载 `StarCard.ipa`，无需解压。构建产物保留 14 天，也可以用 Run workflow 再次生成。私有仓库使用 GitHub 的 macOS 构建额度。

在装有 Xcode 26 或更高版本及 iOS SDK 的 Mac 上，也可以进入 StarCard 子目录后运行 `bash build-ipa.sh`，输出为 `dist/StarCard.ipa`。

脚本使用 Xcode 的 Swift 编译器编译 arm64 真机版本，保留 app.starcard.localpicker 和照片添加权限。IPA 从 StarCard/Assets.xcassets 编译浅色和深色选片导出图标，并校验 iPhone 和 iPad 的图标配置。工作流会对解包副本做临时签名和验签测试，上传的 IPA 保持未签名。请先保存到「文件」，再从签名工具导入本地文件。私有仓库的下载链接需要登录 GitHub，直接粘贴到签名工具中可能下载到登录页。

**请先用样片测试。** 评分和同步会直接改写所选目录中的原文件，可能同时改写配对的 RAW 和 JPG，没有自动备份或撤销功能。
