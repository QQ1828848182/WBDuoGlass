# WBDuoGlass 微博玻璃开关

在 iPhone 上直接开关**微博**的液态玻璃灰度实验。不注入、不重签微博、不需要越狱——改的是微博本地的 AB 实验缓存。

做法移植自 [PIE-xu/WCDuoGlass](https://github.com/PIE-xu/WCDuoGlass)（微信版），把目标换成了微博：

| 项 | 微信（原版） | 微博（本版） |
| --- | --- | --- |
| 目标 App | com.tencent.xin | com.sina.weibo |
| 实验存储 | Library/Caches/`<hash>`/mmexpt（MMKV） | Library/Preferences 的 `WBAB2*.plist` + `com.sina.weibo.plist`（Alchemy） |
| 主开关 | `clicfg_ios26_redesign_enabled` | `p_current_liquidGlass_tab_enable` |

## 原理

微博的液态玻璃不是本地开关，而是服务端 AB 实验下发，落盘在：

- `Library/Preferences/WBAB2GlobalConfiguration.plist` → `WBAB2ServerABDictionaryConfiguration`
- `Library/Preferences/<uid>_WBAB2Configuration.plist`（每个登录账号一份）
- `Library/Preferences/com.sina.weibo.plist` → `com.mobileconfig.alchemy.session-user-<uid>`

本工具通过 [worse_query](https://github.com/forcequitOS/worse_query) 申请沙盒扩展，读写微博容器的这几个 plist：

- 打开开关：把三个键写成 `true`（账号未下发该键时也会补上）
- 关闭开关：按第一次修改前记录的快照还原，原本不存在的键会被删除
- 写入前请**彻底退出微博**；写入后默认给 AB 配置文件加 `UF_IMMUTABLE` 锁，防止微博启动时用服务端拉取的配置覆盖
- 每次写入前可备份，最多保留 10 份

三个可控实验：

| 键 | 说明 |
| --- | --- |
| `p_current_liquidGlass_tab_enable` | 液态玻璃底栏（主开关） |
| `p_feed_detail_dyna_bottom_bar_glass_search_enable` | 详情页动态底栏玻璃搜索 |
| `p_enable_feed_detail_glass_height` | 详情页玻璃高度 |

## 兼容性

- iOS 26+ 才可能有液态玻璃效果；本工具只负责把本地实验值改成 `true`，**账号是否被服务端灰度、微博 iOS 客户端是否已实现渲染，不由本工具决定**。
- 支持 iOS 27.3 beta 1 及以下；iOS 26.x 需要 alt flags（自动尝试）。
- 能否访问微博容器以「诊断」页的结果为准。
- 签名所用的证书/描述文件必须提供至少一个可用的 App Group；签名工具改写了 Group 时，可在 App 内「设置 → App Group」手动指定。

## 使用

1. 安装 IPA（侧载/TrollStore），重签时保留 App Groups。
2. 打开 App → 自动检测 → 看到「已连接 · N 个账号」。
3. 彻底退出微博（上滑结束进程）。
4. 打开「液态玻璃底栏」开关，再打开微博查看效果。
5. 若无效，先看「诊断」页：确认容器/偏好目录/授权都正常，再确认账号是否被灰度。
6. 确认生效后可点「解锁缓存」，让微博恢复正常同步。

## 构建

需要 Xcode 和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)：

```sh
xcodegen generate
xcodebuild -project WBDuoGlass.xcodeproj -scheme WBDuoGlass \
  -configuration Release -sdk iphoneos CODE_SIGNING_ALLOWED=NO
```

也可以在 GitHub Actions 里构建：推送到 `main` 会生成**未签名** IPA（Artifacts），由你自己的签名工具重签。

### 安装与闪退排查

- 未签名 IPA 不能直接装，必须用 AltStore / SideStore / Sideloadly / TrollStore 等重签。
- 沙盒逃逸依赖 App Group：免费 Apple ID 的证书不能加 App Groups，重签后本工具无法读取微博容器（App 会正常打开，但显示「未定位」）。
- 如果要真正生效，签名所用的证书/描述文件必须至少包含一个 App Group，或用 TrollStore（ldid 签名）。
- 如果**打开即闪退**：多为签名/entitlements 与原签名冲突（例如把带 App Group 的包用不支持 App Groups 的证书重签）。装未签名包后让工具重签即可；仍闪退请在「文件」App 里找到 `微博玻璃开关/WBDuoGlass-launch.log` 并反馈。

## 鸣谢

- [PIE-xu/WCDuoGlass](https://github.com/PIE-xu/WCDuoGlass)：本项目基于它的微信版改写
- [forcequitOS / Taj C — worse_query](https://github.com/forcequitOS/worse_query)：沙盒逃逸
- 微博 AB 缓存结构来自对 `Library` 目录样本的静态分析

## 免责声明

本项目仅供学习交流。修改前请备份数据，修改实验缓存可能导致 App 功能异常，使用者须自行承担风险。微博的实验键名可能随版本变化，升级后可能失效。

## 许可证

GNU GPL v3（沿用上游 WCDuoGlass）。