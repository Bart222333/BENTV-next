import XCTest
import SwiftUI
import AppKit

/// 一次性效果图渲染：侧边栏新顺序/可收起分组 + 订阅行收起/展开两态。
/// 产出 /tmp/bentv-mock.png 供用户过目（不动真实视图）。
final class MockRenderTests: XCTestCase {
    @MainActor
    func testRenderMock() throws {
        let renderer = ImageRenderer(content: MockView()
            .frame(width: 1060, height: 640))
        renderer.scale = 2
        guard let img = renderer.cgImage else {
            XCTFail("ImageRenderer 无输出")
            return
        }
        let rep = NSBitmapImageRep(cgImage: img)
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let out = URL(fileURLWithPath: "/tmp/bentv-mock.png")
        try data.write(to: out)
        print("[mock] wrote \(out.path)")
    }
}

// MARK: - mock 视图（静态复刻设计稿）

private let sideBlue = Color(red: 0, green: 122 / 255.0, blue: 1)
private let sageGreen = Color(red: 61 / 255.0, green: 122 / 255.0, blue: 90 / 255.0)

private struct MockView: View {
    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 250)
            Divider()
            pane.frame(maxWidth: .infinity)
        }
        .background(Color(white: 0.98))
    }

    // MARK: 侧边栏

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            groupHeader("点播", "play.rectangle.fill")
            child("Pornhub", "puzzlepiece.extension")
            child("玩偶聚合", "globe")
            child("AV", "globe")
            topRow("直播", "play.tv.fill")
            topRow("收藏", "heart.fill")
            topRow("最近播放", "clock.fill")
            groupHeader("订阅管理", "square.grid.2x2.fill")
            child("订阅", "doc.text")
            child("站源", "play.rectangle")
            topRow("全部来源", "square.stack.3d.up.fill")
            topRow("设置", "gearshape.fill")
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 2) {
                Text("① 点播置顶、全部来源移到设置上面")
                Text("② 分组可收起：点分组名切换（无箭头）")
                Text("③ 一级填充 / 二级线条")
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .padding(8)
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(white: 0.94))
    }

    private func topRow(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(sideBlue)
            Text(title).font(.system(size: 14))
        }
        .padding(.vertical, 4)
    }

    private func groupHeader(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(sideBlue)
            Text(title).font(.system(size: 14, weight: .medium))
        }
        .padding(.vertical, 4)
    }

    private func child(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(sideBlue)
            Text(title).font(.system(size: 13))
        }
        .padding(.leading, 22)
        .padding(.vertical, 3)
    }

    // MARK: 订阅面板

    private var pane: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("订阅（m3u / 文件频道列表）")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Divider()
            mockRow(title: "qqlive", expanded: false)
            Divider().opacity(0.4)
            mockRow(title: "qqlive", expanded: true,
                    summary: "远程订阅 · 223 频道 · https://live.ottiptv.cc/iptv.m3u?userid=7882000888&sign=f5dc8d93…（中段截断）")
            Divider().opacity(0.4)
            mockRow(title: "本地订阅", selected: false, enabled: false, expanded: false)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 2) {
                Text("④ 订阅行默认收起：只显示标题行，摘要不显示全")
                Text("⑤ 开关/铅笔/删除贴近标题排布，不再甩到最右")
                Text("⑥ 点标题旁小箭头展开/收起摘要行")
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .padding(8)
        }
        .padding(14)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func mockRow(title: String, selected: Bool = true, enabled: Bool = true,
                         expanded: Bool, summary: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: selected ? "link" : "doc.text")
                    .font(.system(size: 13))
                    .foregroundStyle(sageGreen)
                Text(title).font(.system(size: 14))
                if selected {
                    mockBadge("使用中", fill: sageGreen.opacity(0.18), text: sageGreen)
                }
                if !enabled {
                    mockBadge("已停用", fill: Color.secondary.opacity(0.15), text: .secondary)
                }
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                Text("启用").font(.system(size: 10)).foregroundStyle(.secondary)
                mockSwitch(on: enabled)
                Text("刷新").font(.system(size: 10)).foregroundStyle(.secondary)
                mockSwitch(on: enabled)
                Image(systemName: "pencil")
                    .font(.system(size: 12, weight: .medium))
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .medium))
            }
            if let summary {
                Text(summary)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.vertical, 4)
    }

    private func mockBadge(_ text: String, fill: Color, text color: Color) -> some View {
        Text(text)
            .font(.system(size: 10))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(fill))
            .foregroundStyle(color)
    }

    private func mockSwitch(on: Bool) -> some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(on ? sageGreen : Color.secondary.opacity(0.3))
            .frame(width: 32, height: 18)
            .overlay(
                Circle()
                    .fill(.white)
                    .frame(width: 14, height: 14)
                    .offset(x: on ? 7 : -7)
            )
    }
}