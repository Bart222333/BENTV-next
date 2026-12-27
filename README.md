# BENTV-next

BENTV 重写版：自研 SwiftUI + SwiftData 影音壳子，替代「闭源 APTV 二进制 + dylib 注入」方案。

- 技术方案：`../BENTV-重写技术方案.md`
- UI 设计基准：`../BENTV-UI设计基准.md`
- 参考源码：`../参考源码/`（映匣 / OKVideoMac / QuickJS-Swift / CatVodSpider / webtv）

## 当前进度

- [x] **M0 骨架**：SPM 多 target 工程、SwiftData 数据模型、鼠尾草绿主题、主窗口分区壳、设置 7 页签壳、构建/安装脚本
- [ ] M1 m3u 解析 + 订阅管理 + 频道列表 + KSPlayer 播放 + 收藏/最近播放
- [ ] M2 旧库数据迁移
- [ ] M3 EPG + 回看
- [ ] M4 功能对齐（备选频道/自动刷新/聚合订阅/网站源/设置全量）
- [ ] M5 打磨替换
- [ ] M6–M8 TVBox 站源（HTTP 站 → JS spider → Python spider + webHome 桥）

## 构建与安装

```bash
./Scripts/build.sh      # xcodegen generate + xcodebuild Release
./Scripts/install.sh    # 构建 + 装到 /Applications/BENTV-next.app + 启动
```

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
