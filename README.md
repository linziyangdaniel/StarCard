# 星选 StarCard

星选是一款面向 iPad 和 iPhone 的选片工具。把相机 SD 卡接到设备上，就能直接浏览、标星和筛选原片，不必先把整张卡导入图库。适用于 iOS / iPadOS 17 或更新版本；在兼容的 iOS / iPadOS 26 环境中支持 Liquid Glass 界面。

## 主要功能

- **边看边选。** 支持 JPG / JPEG，以及佳能 CR2 / CR3、尼康 NEF / NRW、索尼 ARW、松下 RW2、富士 RAF、DNG 等 RAW 格式。可按格式和多个星级同时筛选。
- **RAW + JPG 配对。** 同目录、同名且没有歧义的 RAW 和 JPG 可以合并显示。支持分别预览、联动标星，以及按较高评级、以 RAW 为准或以 JPG 为准同步。RAW 能否预览和写入评级取决于文件结构和系统支持；锁形图标表示不能安全写入。
- **全屏与键盘。** 可滑动翻页、缩放查看细节。外接键盘用 ← / → 切片，数字 1–5 标星，0 清除，Esc 退出预览。
- **只导出选中的照片。** 可添加到系统「照片」，或直接复制到指定文件夹。批量重命名支持前缀、起始编号和位数；同一对 RAW / JPG 共用编号，跳过已占用的名字，只改副本名称。

## 快速上手

1. 接上读卡器和 SD 卡，打开星选。点「添加位置」，在「文件」里选择卡根目录或 DCIM。
2. 在图库顶部选择格式和想看的星级。点照片进入全屏，点击星星或用键盘标星。配对星级不一致时，可在右上角「…」选择同步规则，再点双箭头；有勾选时，图库同步只处理所选组。
3. 勾选要带走的照片，选择添加到「照片」或「存到文件夹」。需要统一命名时，先预览。例如用前缀 `旅行_`、从 1 开始、4 位，第一组可导出为 `旅行_0001.JPG` 和 `旅行_0001.DNG`。

> **先用样片试写。** 标星、清除和同步会直接改写原文件，即便只显示 RAW，也可能同时改写配对的 JPG。没有自动备份或撤销；写入时不要拔卡。RAW 没有安全写入位置时会跳过。已有 XMP 旁车可能辅助显示，但不会随批量复制带走，也不用于两份原片的同步。配对文件逐份复制；若拷贝中断，请检查目的地是否齐全。

## 安装与构建

- **未签名 IPA：** 打开仓库的 [Releases](../../releases) 查看可下载版本。未签名 IPA 不能直接安装；先保存到「文件」，再用自己的签名流程签名和安装。
- **在 iPad 运行源码：** 下载源码并解压，在 Apple Swift Playground 中打开整个 [StarCard.swiftpm](StarCard/StarCard.swiftpm) 工程。首次运行可选择 [TestCard](StarCard/TestCard) 或 [DNG-Test](StarCard/DNG-Test) 测试目录。
- **在 Mac 构建：** 安装 Xcode 26 或更新版及 iOS SDK，在仓库根目录运行 `cd StarCard && bash build-ipa.sh`。产物为 `StarCard/dist/StarCard.ipa`（相对仓库根目录）。
- **GitHub Actions：** 打开 [Build StarCard unsigned IPA](../../actions/workflows/unsigned.yml)，选择成功运行，在 Artifacts 下载 `StarCard.ipa`。Actions 产物保留 14 天；已发布的版本请优先从 Releases 下载。

更多 RAW 格式、写入规则和测试步骤见[详细说明](StarCard/README.txt)。
