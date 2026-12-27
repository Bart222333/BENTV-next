# BENTV-next

BENTV 重写版：自研 SwiftUI + SwiftData 影音壳子，替代「闭源 APTV 二进制 + dylib 注入」方案。

- 技术方案：`../BENTV-重写技术方案.md`
- UI 设计基准：`../BENTV-UI设计基准.md`
- 参考源码：`../参考源码/`（映匣 / OKVideoMac / QuickJS-Swift / CatVodSpider / webtv）

## 当前进度

- [x] **M0 骨架**：SPM 多 target 工程、SwiftData 数据模型、鼠尾草绿主题、主窗口分区壳、设置 7 页签壳、构建/安装脚本
- [x] **M1 核心播放面**：m3u/m3u8/txt 解析器（8 项单测全绿：属性/EXTGRP/头指令/同名合并/txt/回看属性）、订阅管理（URL/文件/单频道 + 使用/启用/删除）、频道列表（配置选择/分组过滤/搜索/收藏/备选）、KSPlayer 播放（双内核 + 毛玻璃顶栏 + 错误提示）、收藏/最近播放（含清空）
- [x] **M2 工具链**：旧库抽取/两段式探活/带头补查/回写清理全链路完成——23014 频道清理至 **10403 有效**（备份 `private.sqlite.bak-pre-clean`）；App 内「旧版迁移」按钮就绪（读 `Tools/old-db-channels-valid.json`，单测 10/10）
- [ ] M2 收尾：App 内点击迁移按钮实测 + 播放偏好（audioTrack 等）搬迁
- [x] **M4 部分**：聚合视图（全部来源）/网站源 webHome 内嵌浏览/设置 6 页签全量/订阅自动刷新调度（`9bcb71b` `4a70ede`）
- [x] **M6 第一批**：TVBox 站源 type=1/2 苹果 CMS HTTP 站——配置导入（URL/文件）+ 站点选择 + 首页/分类网格分页 + 搜索 + 详情线路剧集 + KSPlayer 播放（BTvod 单测 5/5 活接口验证）
- [x] **M7 JS spider**：QuickJS（quickjs-ng v0.17 MIT）SPM C target 内嵌 + `req`/`console` 原生桥 + `__JS_SPIDER__` 约定；点播面接通 type=3 .js 站（home/分类/搜索/详情/play 变换）；vod_id 容错 Int/String（maccms 与 drpy 双方言）；BTvod 单测 10/10（含真实 .js spider 全生命周期）
- [ ] M3 EPG + 回看
- [ ] M4 余项（预览图缓存、备选自动切换实装）
- [ ] M5 打磨替换
- [x] **M8**：Python spider sidecar（python3 子进程 + base.spider 桌面桩 + 红果真实脚本验证）+ Widget 协议兼容层（Widget.http/html 迷你 cheerio + async Promise 泵送）；点播面三引擎（maccms/JS/Python/Widget）全通，单测 15/15

## 构建与安装

```bash
./Scripts/build.sh      # xcodegen generate + xcodebuild Release
./Scripts/install.sh    # 构建 + 装到 /Applications/BENTV-next.app + 启动
```

UI 冒烟用样例：`Samples/示例-直播源.m3u`（从旧库 BLOB 抽的 40 个真地址），订阅管理 → 添加 → 文件 即可导入试播。

## 工程结构

```
App/                  SwiftUI 入口、主窗口（RootView）、设置（SettingsRootView）
Packages/BTCore/      SwiftData 数据模型与持久化
Packages/BTPlayer/    播放层（M1 接 KSPlayer）
Packages/BTvod/       TVBox 站源 DTO（M6）
Packages/BTUI/        主题与共享组件（低饱和深绿）
Scripts/              build / install
project.yml           XcodeGen 工程描述（BENTV.xcodeproj 为生成物，不入库）
```

## 约定

- bundle id 沿用 `local.bart222.BENTV`（TCC/签名/数据连续，决策见技术方案 §八）
- 最低系统 macOS 14；固定自签名 `Peter Local Code Signing`
- 提交规范：完成一个完整功能并验证后单次 commit
