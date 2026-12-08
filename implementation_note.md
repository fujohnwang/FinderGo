# FinderGo 维护改造说明

## 本次改动

- Bundle ID 从 `com.onmyway133.FinderGo` 改为 `com.fujohnwang.FinderGo`，Finder Sync 扩展同步改为 `com.fujohnwang.FinderGo.FinderSyncExtension`；`install.sh`、README 中相关路径/命令已同步。
- 版本从 1.4 (build 1) 升到 1.5.4 (build 6)，主 app 与扩展的 Info.plist 保持一致。
- Finder Sync 工具栏图标：使用 `assets/Rocket-Powered_Flying_Turtle.png`，裁掉透明留白后适配 18/36/54px（1x/2x/3x），代码里把 `toolbarItemImage` 逻辑尺寸固定为 18×18pt。
- `AppIcon`：使用同一张 `Rocket-Powered_Flying_Turtle.png`（1254×1254，自带浅色圆角方块背景），裁掉透明留白后生成 10 个尺寸，让背景铺满标准图标区域，避免 macOS 27 在 Get Info / 工具栏里露出系统灰底。
- `Images/Icon.png`（README 头图）同步为新图标。
- `assets/` 目录是设计源文件（PNG/ICNS），没有打进 app bundle；是否提交到 git 由你决定。旧的 `findergogogo.png` / `FinderGo.icns` 已被新素材取代。
- 换 bundle ID 后，Finder 的 `com.apple.finder` 工具栏配置（`NSToolbar Configuration Browser`）和 `FXSyncExtensionToolbarItemsAutomaticallyAdded` 里可能残留旧扩展 ID，导致 Customize Toolbar 继续使用旧缓存图标；需要把旧 ID 替换/清理。新用户不受影响。
- `MACOSX_DEPLOYMENT_TARGET` 从 10.12 升到 12.0。原因：Xcode 27 支持的最低部署目标是 12.0，10.12 会直接构建失败。代价：不再支持 macOS 10.12–11.x。
- Release 显式 `ARCHS = arm64 x86_64`、`ONLY_ACTIVE_ARCH = NO`，保证 universal；Debug 保留 `ONLY_ACTIVE_ARCH = YES` 以加快本地开发。
- Release 开启 `ENABLE_HARDENED_RUNTIME = YES`（公证要求）。
- 扩展 target 的 `DEVELOPMENT_TEAM` 从原作者 `T78DK947F2` 改为 `NG744CF46S`。
- 新增 `release.sh`：archive（不签名）→ 校验双架构 → 手动 codesign（先 appex 后 app）→ 打包并签名 DMG → asc 公证 → staple → spctl 校验。

## 取舍与注意事项

- 签名没有走 `xcodebuild -exportArchive`，而是 archive 时关闭签名，再用 `codesign --options runtime --timestamp` 手动签。原因：Developer ID 自动签名/描述文件流程对这类旧项目更复杂，手动签名更可控；当前 entitlements 只有 sandbox + user-selected，不需要 provisioning profile。
- 公证使用 `asc notarization`（Notary API v2）。默认 asc profile `fujohnwang` 的私钥是 symlink，asc 拒绝读取；脚本默认使用 keychain 里的 `mkdown` profile，可通过 `ASC_PROFILE` 覆盖。
- 只对最终 DMG 做了公证和 staple；app 本体在公证范围内，但没有单独 staple。首次从 DMG 拖出后启动需要联网完成一次 Gatekeeper 校验；如需完全离线首次启动，需要额外先对 app 的 zip 公证并 staple。
- `xcodebuild test` 仍会失败：app 启动后约 0.01s 自动退出，测试 runner（unit test host / UI test）无法建立连接。这是原项目的 app 行为与占位测试导致的历史问题，本次未改。
- README 里的 GitHub 链接（releases / 原作者 issues 等）未改；当前 fork 尚未 push（`fujohnwang/FinderGo` 不存在）。push 后建议替换成自己的仓库地址。
- `install.sh` 仍从原作者 GitHub 仓库下载 3 个 `.scpt`（脚本内容未变）；fork push 后建议改成自己的仓库地址，或直接从 app bundle 复制。
- 测试 target 的 Info.plist 版本仍是 1.2.0；它们不参与发布，未改动。
- project 级 `CODE_SIGN_IDENTITY = "-"`（ad-hoc）保留，便于日常 Xcode Run；发布脚本会完全重签。

## 常用命令

```sh
./release.sh                    # 完整发布流程
ASC_PROFILE=foo ./release.sh    # 指定 asc 凭证 profile
TEAM_ID=... SIGN_IDENTITY=... ./release.sh
```
