# 真灵动岛 / ZhenLingDongDao

面向 **iOS 16+ / iPhone 14 Pro 系列（带灵动岛）** 的无根越狱插件。
拦截你勾选的应用的通知，把通知内容呈现在系统灵动岛区域；设置里内嵌「真灵动岛」菜单。

- 目标机型：iPhone 14 Pro / 14 Pro Max（灵动岛硬件）
- 系统：iOS 16.x（Dopamine 无根越狱，rootless）
- 包名：`com.zhenlingdongdao.tweak`

---

## 关于「原生灵动岛」的边界（务必先读）

iOS 的灵动岛有两条完全不同的通道：

| 通道 | 谁能用 | API |
|---|---|---|
| **Live Activity（真正的原生上岛）** | 只有 App 自己，且需要 ActivityKit + 后台推送 | `Activity.request(attributes:contentState:)`，App 的 Bundle ID 与 entitlement 绑定 |
| **系统岛容器（SpringBoard 侧）** | 越狱插件 | `SBSystemApertureViewController` |

也就是说：**越狱插件无法替别的 App 发起 Live Activity**（ActivityKit 只允许 App 为自己的 `activityAttributesType` 请求上岛，且需要一个真实的 App target）。任何宣称"tweak 调用 ActivityKit 让任意 App 通知上岛"的做法都不成立。

本插件的做法是后者：拿到 SpringBoard 的 `SBSystemApertureViewController`，把内容挂进**系统岛所在的同一个窗口层级**（位置、尺寸、圆角、展开/收起的时序都跟随系统岛），因此视觉上与原生岛一致，不会出现"自己画一个黑色胶囊悬在屏幕上"的割裂感。

如果你要的是**真正由 App 主动发起的 Live Activity**，那需要另外写一个 App（ActivityKit + 推送），插件侧只能做"通知 → 岛"的转译。

---

## 功能

### 设置菜单（设置 → 真灵动岛）

| 分组 | 项目 | 说明 |
|---|---|---|
| 灵动通知设置 | 开启灵动通知 | 总开关 |
| 样式 | 通知窗口样式 | 标准（双行不滚动）/ 紧凑（单行滚动）/ 迷你（同行滚动） |
| 手势 | 点击事件操作 | 默认事件（打开 App）/ 展开收起 / 无操作 |
| 手势 | 下拉手势操作 | 快捷回复（弹输入框，走通知自带的文本回复 action）/ 展开 / 无操作 |
| 其他 | 横屏禁灵动岛 | 横屏时不上岛 |
| 其他 | 滚动结束隐藏 | 滚动结束后自动收起 |
| 其他 | 退后台震动 | 上岛时震动一次 |
| 其他 | 保留系统横幅 | 上岛的同时是否仍然弹横幅 |
| 其他 | 内容滚动速度 | 1–15，默认 8 |
| 其他 | 通知停留时长 | 1–15 秒，默认 6 |
| 通知堆叠与翻页 | 通知堆叠 | 多条通知是否在岛内堆叠 |
| 通知堆叠与翻页 | 翻页方式 | 自动轮播 / 手动左右滑 |
| 通知堆叠与翻页 | 显示条数计数 | 右上角 `1/N` 计数 |
| 通知堆叠与翻页 | 堆叠上限 | 1–10 条，默认 5 |
| 应用 | 选择应用程序 | 列出所有已安装 App（图标 + 名称 + 开关） |

### 上岛行为

- 命中白名单的通知 → 岛展开显示：图标、App 名、时间、标题、正文
- **多条同时到达**：按到达顺序堆叠（上限可配），新到的一条先显示；同 App + 同标题视为同一条，只更新正文
- **翻页**：自动轮播（每条停留 `通知停留时长` 秒后切下一条，走完一轮收起）或手动左右滑；右上角显示 `1/N`
- 三种样式对应三种排版与滚动策略
- 点击：按 `点击事件操作`（默认打开该 App）
- 下拉：按 `下拉手势操作`
- 停留时间到 → 收起 / 隐藏
- 系统岛自身展开时（有 Live Activity 在跑），本插件自动让位隐藏，不打架

---

## 目录结构

```
zhen/
├── artifacts/                      已构建产物归档
│   ├── zhen_1.0.0_rootful.deb       rootful 包（SHA256 AACE628B…E0ED）
│   ├── zhen_1.0.0_rootless.deb      rootless 包
│   ├── extracted-rootful/           deb 解包内容（dylib / prefs bundle / plist）
│   └── extracted-rootless/          同上，/var/jb 前缀版
├── DEB_AUDIT.md                    包内容审计：菜单与功能全量核对
├── .github/workflows/build.yml     GitHub Actions：自动编 rootless + rootful 两个包
├── Makefile                        主工程（tweak）
├── control
├── zhen.plist                      tweak Filter → com.apple.springboard
├── Tweak.xm                        hook：系统岛容器 + 通知横幅
├── ZLIslandManager.h/.m            岛视图、样式、滚动、手势、打开 App
├── ZLPrefs.h/.m                    CFPreferences 读取
├── Preferences/                    PreferenceBundle（设置面板）
│   ├── Makefile
│   ├── ZLPrefHeaders.h             Preferences 私有头的最简声明
│   ├── ZLRootListController.m      设置页
│   ├── ZLAppPickerController.m     应用选择（图标 + 开关）
│   └── Resources/Info.plist
└── layout/Library/PreferenceLoader/Preferences/zhen.plist
```

---

## 构建

### 方式 A：GitHub Actions（你要的方式）

1. 把这个目录推到 GitHub 仓库（保持 `.github/workflows/build.yml` 在仓库根）。
2. Actions 会自动跑 `rootless` 与 `rootful` 两个 job。
3. 跑到 Artifacts 下载 `zhen-lingdongdao-rootless.zip`，里面是 `.deb`。

如果要手动触发：仓库 → Actions → Build 真灵动岛 → Run workflow。

### 方式 B：本地 Theos（必须 macOS）

```sh
export THEOS=~/theos
make clean package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless   # Dopamine
```

**为什么必须 macOS**：iOS 的 `Preferences` / `SpringBoard` 都是 arm64e 进程，只加载
`cpusubtype=2` 且带 PAC(`pacibsp`)/`__AUTH` 段的二进制。Linux 上的 clang + ld64.lld
组合有两个硬伤：

| 阶段 | Linux 表现 |
|---|---|
| 编译 | `-target arm64e-apple-ios15.0` 只把 `.o` 的 cpusubtype 标成 2，**不生成 PAC 指令** |
| 链接 | `ld64.lld` 输出时又把 cpusubtype 归一化成 0(arm64) |

拿这种文件硬改 header 冒充 arm64e，dyld 会报 `bad bind opcode 0x00`（它按 arm64e
的规则解析 rebind，而文件里是 arm64 格式的指针）。所以只能：

- 用 GitHub Actions 的 `macos-latest`（Xcode 的 clang 原生支持 arm64e），或
- 在自己的 Mac 上 `make package`

`tools/check_arch.py` 会检查产物是否真的是 arm64e（cpusubtype + PAC/AUTH），
CI 里跑它，不对就直接失败，不会产出装上去报错的包。


---

## 安装

```sh
# 手机（Dopamine，rootless）
dpkg -i com.zhenlingdongdao.tweak_1.0.0_iphoneos-arm64.deb
killall -9 SpringBoard
```

装完进 **设置 → 真灵动岛**，打开总开关，点「选择应用程序」勾选要上岛的 App。

---

## 调试

```sh
# 看插件有没有加载
log stream --predicate 'process == "SpringBoard"' --style compact | grep -i "zhen\|aperture"

# 手动触发一次上岛（调试用，任意 App 不在白名单也能看到效果）
# 在设置里勾选「信息」，然后给自己发条短信
```

- 没反应先确认：`ls /var/jb/Library/MobileSubstrate/DynamicLibraries/ZhenLingDongDao.dylib`
- `SBSystemApertureViewController` 不存在（非灵动岛机型）→ 插件不会挂载，属正常
- 设置页打不开：确认装了 `preferenceloader`

---

## 已知限制

1. **不是 Live Activity**：见上面「原生灵动岛的边界」。真正 App 自发的上岛需要 App 侧 ActivityKit。
2. **快捷回复**：已接 `NCNotificationRequest` 的文本回复 action（下拉 → 弹输入框 → 经 `NCNotificationDispatcher -performAction:…` 执行）；通知本身不带文本回复 action 时自动回退为「展开」，此时等同于原行为。
3. **只在通知到达时显示**：通知被系统判定为静默（`content.silenced`）时不会出现。
4. **横屏**：横屏禁用开启时不上岛；关闭后也只在竖屏坐标系内布局。
5. 系统岛同时有 Live Activity 时，本插件会让位（隐藏自己），避免叠字。

---

## 下一步可以加

- 通知 action 接入（快捷回复 / 标记已读）
- 通知堆叠（多条同时来，岛内翻页）
- 按 App 单独设置样式与停留时长
- 来电 / 耳机连接的实时状态
