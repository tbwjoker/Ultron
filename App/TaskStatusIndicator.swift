#if !SESSION_TEST
import SwiftUI

// MARK: - Task Indicator Semantics & Geometry

/// 任务状态指示器的统一语义状态（严格区分真实运行态与静态待办态）
enum TaskIndicatorState: Equatable, Sendable {
    /// 仅用于真实活跃执行中（已派发回合进行中 / 关联文档修订中 / RoutineInboxItem.running == true）
    case inProgress
    /// 待审阅：needsInput == false 对应产稿待阅（翠绿呼吸环/点）；needsInput == true 对应等待用户补充/确认（静态暖琥珀环）
    case awaitingReview(needsInput: Bool)
    /// 静态本地待办（绝不旋转）
    case todo(isStarred: Bool)
    /// 点击完成后的 240ms 翠绿打勾弹出瞬态
    case completing
    /// 已解决（静态浅灰线框圆环 + 细对勾）
    case resolved

    /// 供 VoiceOver 朗读的简体中文状态描述
    var accessibilityLabel: String {
        switch self {
        case .inProgress:
            return "进行中"
        case .awaitingReview(needsInput: true):
            return "需要您输入"
        case .awaitingReview(needsInput: false):
            return "待审阅"
        case .todo(isStarred: true):
            return "星标待办"
        case .todo(isStarred: false):
            return "待办"
        case .completing, .resolved:
            return "已完成"
        }
    }

    /// 判断任务文案是否包含澄清/补充输入提示线索（用于区分「需要您输入」与「待审阅」）
    static func hasInputPromptCue(for task: UltronTask) -> Bool {
        let joined = [task.title, task.note ?? "", task.sourceLinePreview ?? ""].joined(separator: " ")
        return joined.contains("输入")
            || joined.contains("补充")
            || joined.contains("澄清")
            || joined.contains("?")
            || joined.contains("？")
    }

    /// 按统一优先级将 `UltronTask` 与真实运行态信号映射为指示器状态
    /// - Parameters:
    ///   - task: 本地/云同步任务模型
    ///   - isRunning: 仅当命中 `runningTaskIDs` 等真实活跃运行信号时传 `true`（严禁对静止 `.active` 传 `true`）
    ///   - isCompleting: 是否处于点击完成后的 240ms 翠绿打勾弹出瞬态
    ///   - hasPendingInputRequest: 该任务所在活跃回合是否存在未决 `clarify`/`approval` 请求（存在时立即停转并呈静态琥珀环）
    static func resolve(
        for task: UltronTask,
        isRunning: Bool = false,
        isCompleting: Bool = false,
        hasPendingInputRequest: Bool = false
    ) -> TaskIndicatorState {
        if isCompleting {
            return .completing
        }
        if hasPendingInputRequest && task.status != .resolved {
            return .awaitingReview(needsInput: true)
        }
        if isRunning && task.status != .resolved {
            return .inProgress
        }
        switch task.status {
        case .awaitingReview:
            return .awaitingReview(needsInput: hasInputPromptCue(for: task))
        case .resolved:
            return .resolved
        case .active:
            return .todo(isStarred: task.isStarred)
        }
    }
}

/// 匹配 Claude Duet 三种标准尺寸与详情步骤行变体
enum TaskIndicatorSize: Equatable, Sendable {
    /// 任务列表行 & 频道主页任务行（外径 18pt，占位 22×22pt）
    case row
    /// 任务详情 / 线程顶栏状态胶囊（外径 14pt，占位 16×16pt）
    case headerPill
    /// 聊天流内联任务链接 / 紧凑任务行（外径 12.5pt，占位 14×14pt）
    case inline
    /// 任务详情「正在执行的操作」单步 270° 开口旋转弧（外径 15pt，占位 18×18pt，无底轨）
    case stepOpenArc

    /// 视觉外径（pt）
    var diameter: CGFloat {
        switch self {
        case .row: return 18
        case .headerPill: return 14
        case .inline: return 12.5
        case .stepOpenArc: return 15
        }
    }

    /// 布局占位框边长（pt）
    var frameSize: CGFloat {
        switch self {
        case .row: return 22
        case .headerPill: return 16
        case .inline: return 14
        case .stepOpenArc: return 18
        }
    }

    /// 进行中底轨圆环线宽（pt；`.stepOpenArc` 无底轨）
    var trackLineWidth: CGFloat {
        switch self {
        case .row: return 1.6
        case .headerPill: return 1.4
        case .inline: return 1.2
        case .stepOpenArc: return 0
        }
    }

    /// 进行中旋转扫弧与「需要您输入」静态环线宽（pt）
    var arcLineWidth: CGFloat {
        switch self {
        case .row: return 1.8
        case .headerPill: return 1.5
        case .inline: return 1.35
        case .stepOpenArc: return 1.6
        }
    }

    /// 普通静态待办与待审阅外环线宽（pt）
    var ringLineWidth: CGFloat {
        switch self {
        case .row: return 1.5
        case .headerPill: return 1.35
        case .inline: return 1.2
        case .stepOpenArc: return 1.45
        }
    }

    fileprivate var resolvedLineWidth: CGFloat {
        switch self {
        case .row: return 1.45
        case .headerPill: return 1.3
        case .inline: return 1.15
        case .stepOpenArc: return 1.4
        }
    }

    fileprivate var completingCheckFontSize: CGFloat {
        switch self {
        case .row: return 9.5
        case .headerPill: return 7.5
        case .inline: return 7.0
        case .stepOpenArc: return 8.0
        }
    }

    fileprivate var resolvedCheckFontSize: CGFloat {
        switch self {
        case .row: return 9.0
        case .headerPill: return 7.0
        case .inline: return 6.5
        case .stepOpenArc: return 7.5
        }
    }

    /// 使居中 `.stroke(lineWidth: arcLineWidth)` 的视觉外径精确等于 `diameter`
    fileprivate var strokeCenterDiameter: CGFloat {
        max(4, diameter - arcLineWidth)
    }

    /// 待审阅呼吸内圆直径：略微搭接外环内缘，使满态无锯齿缝隙
    fileprivate var reviewCoreDiameter: CGFloat {
        max(4, diameter - ringLineWidth * 1.2)
    }
}

// MARK: - Task Status Indicator View

/// 跨场景复用的低功耗任务状态指示器
/// - 使用 Core Animation GPU 驱动 `.linear(duration: 1.15).repeatForever(autoreverses: false)`，
///   零 SwiftUI 每帧重绘开销，且半径全程恒定不抖动；
/// - 监听 `scenePhase`、`isActive`（Tab/Sheet 可见性）与 `onAppear`/`onDisappear`，离屏或退后台即刻卸载重复动画避免空转耗电；
/// - 支持按 `phaseSeed` 错峰初始相位角，复现多任务自然异步旋转；
/// - 完整遵循 `accessibilityReduceMotion` 与简体中文 VoiceOver 状态朗读。
struct TaskStatusIndicatorView: View {
    let state: TaskIndicatorState
    let size: TaskIndicatorSize
    let palette: UltronPalette
    /// 宿主页面是否处于前台可见（如 `selectedTab == .today`），离屏时自动暂停 GPU 动画
    let isActive: Bool
    /// 稳定哈希种子（如 `task.id.hashValue`），用于多行同时旋转时的初始相位错峰
    let phaseSeed: Int

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isVisible = false

    init(
        state: TaskIndicatorState,
        size: TaskIndicatorSize = .row,
        palette: UltronPalette,
        isActive: Bool = true,
        phaseSeed: Int = 0
    ) {
        self.state = state
        self.size = size
        self.palette = palette
        self.isActive = isActive
        self.phaseSeed = phaseSeed
    }

    private var baseAngleDegrees: Double {
        -90.0 + Double(phaseSeed.magnitude % 360)
    }

    private var shouldAnimateSpin: Bool {
        state == .inProgress
            && isActive
            && isVisible
            && scenePhase == .active
            && !reduceMotion
    }

    private var shouldAnimateBreathe: Bool {
        state == .awaitingReview(needsInput: false)
            && isActive
            && isVisible
            && scenePhase == .active
            && !reduceMotion
    }

    var body: some View {
        ZStack {
            switch state {
            case .inProgress:
                inProgressIndicator
            case .awaitingReview(let needsInput):
                awaitingReviewIndicator(needsInput: needsInput)
            case .todo(let isStarred):
                todoIndicator(isStarred: isStarred)
            case .completing:
                completingIndicator
            case .resolved:
                resolvedIndicator
            }
        }
        .frame(width: size.frameSize, height: size.frameSize, alignment: .center)
        .scaleEffect(state == .completing && !reduceMotion ? 1.10 : 1.0)
        .animation(
            UltronMotion.resolve(UltronMotion.pop, reduceMotion: reduceMotion),
            value: state == .completing
        )
        .onAppear {
            isVisible = true
        }
        .onDisappear {
            isVisible = false
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.accessibilityLabel)
    }

    // MARK: - State Renderers

    @ViewBuilder
    private var inProgressIndicator: some View {
        if size == .stepOpenArc {
            if shouldAnimateSpin {
                SpinningArcView(
                    trimEnd: 0.75,
                    strokeStyle: palette.taskStepOpenArc,
                    lineWidth: size.arcLineWidth,
                    ringDiameter: size.strokeCenterDiameter,
                    baseAngle: baseAngleDegrees
                )
                .id(phaseSeed)
            } else {
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(
                        palette.taskStepOpenArc,
                        style: StrokeStyle(lineWidth: size.arcLineWidth, lineCap: .round)
                    )
                    .frame(width: size.strokeCenterDiameter, height: size.strokeCenterDiameter)
                    .rotationEffect(.degrees(reduceMotion ? -90 : baseAngleDegrees))
            }
        } else {
            ZStack {
                Circle()
                    .stroke(palette.taskRunningTrack, lineWidth: size.trackLineWidth)
                    .frame(width: size.strokeCenterDiameter, height: size.strokeCenterDiameter)

                if shouldAnimateSpin {
                    SpinningArcView(
                        trimEnd: 0.30,
                        strokeStyle: inProgressSweepGradient,
                        lineWidth: size.arcLineWidth,
                        ringDiameter: size.strokeCenterDiameter,
                        baseAngle: baseAngleDegrees
                    )
                    .id(phaseSeed)
                } else if reduceMotion {
                    Circle()
                        .trim(from: 0, to: 2.0 / 3.0)
                        .stroke(
                            palette.taskRunningArc.opacity(palette.isDark ? 0.90 : 0.86),
                            style: StrokeStyle(lineWidth: size.arcLineWidth, lineCap: .round)
                        )
                        .frame(width: size.strokeCenterDiameter, height: size.strokeCenterDiameter)
                        .rotationEffect(.degrees(-90))
                } else {
                    Circle()
                        .trim(from: 0, to: 0.30)
                        .stroke(
                            inProgressSweepGradient,
                            style: StrokeStyle(lineWidth: size.arcLineWidth, lineCap: .round)
                        )
                        .frame(width: size.strokeCenterDiameter, height: size.strokeCenterDiameter)
                        .rotationEffect(.degrees(baseAngleDegrees))
                }
            }
        }
    }

    @ViewBuilder
    private func awaitingReviewIndicator(needsInput: Bool) -> some View {
        if needsInput {
            Circle()
                .strokeBorder(palette.taskNeedsInputAmber, lineWidth: size.arcLineWidth)
                .frame(width: size.diameter, height: size.diameter)
        } else {
            ZStack {
                Circle()
                    .strokeBorder(palette.taskReviewEmerald, lineWidth: size.ringLineWidth)
                    .frame(width: size.diameter, height: size.diameter)

                if shouldAnimateBreathe {
                    BreathingReviewCoreView(
                        color: palette.taskReviewEmerald,
                        coreDiameter: size.reviewCoreDiameter
                    )
                } else {
                    Circle()
                        .fill(palette.taskReviewEmerald.opacity(0.88))
                        .frame(width: size.diameter * 0.48, height: size.diameter * 0.48)
                }
            }
        }
    }

    private func todoIndicator(isStarred: Bool) -> some View {
        Circle()
            .strokeBorder(
                isStarred ? palette.taskStarredTodoRing : palette.taskTodoRing,
                lineWidth: size.ringLineWidth
            )
            .frame(width: size.diameter, height: size.diameter)
    }

    private var completingIndicator: some View {
        ZStack {
            Circle()
                .fill(palette.taskReviewEmerald)
                .frame(width: size.diameter, height: size.diameter)
            Image(systemName: "checkmark")
                .font(.system(size: size.completingCheckFontSize, weight: .bold))
                .foregroundStyle(Color.white)
        }
    }

    private var resolvedIndicator: some View {
        ZStack {
            Circle()
                .strokeBorder(palette.taskResolvedRing, lineWidth: size.resolvedLineWidth)
                .frame(width: size.diameter, height: size.diameter)
            Image(systemName: "checkmark")
                .font(.system(size: size.resolvedCheckFontSize, weight: .semibold))
                .foregroundStyle(palette.taskResolvedCheck)
        }
    }

    /// 彗尾渐变覆盖 `0°...108°` 扫弧及其两端圆头（`-15°...345°` 避免尾端圆头采样到头端高不透明度）
    private var inProgressSweepGradient: AngularGradient {
        let arc = palette.taskRunningArc
        let tailOpacity: Double = palette.isDark ? 0.16 : 0.14
        let midOpacity: Double = palette.isDark ? 0.54 : 0.50
        let headOpacity: Double = palette.isDark ? 0.92 : 0.88
        return AngularGradient(
            gradient: Gradient(stops: [
                .init(color: arc.opacity(tailOpacity), location: 0.0),
                .init(color: arc.opacity(tailOpacity), location: 0.042),
                .init(color: arc.opacity(midOpacity), location: 0.192),
                .init(color: arc.opacity(headOpacity), location: 0.342),
                .init(color: arc.opacity(headOpacity), location: 0.380),
                .init(color: arc.opacity(tailOpacity), location: 1.0)
            ]),
            center: .center,
            startAngle: .degrees(-15),
            endAngle: .degrees(345)
        )
    }
}

// MARK: - Isolated GPU-Driven Animation Subviews

/// 独立旋转子视图：仅在可见且前台活跃时挂载，卸载即彻底释放 Core Animation `repeatForever` 图层动画
private struct SpinningArcView<S: ShapeStyle>: View {
    let trimEnd: CGFloat
    let strokeStyle: S
    let lineWidth: CGFloat
    let ringDiameter: CGFloat
    let baseAngle: Double

    @State private var isSpinning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: trimEnd)
            .stroke(strokeStyle, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .frame(width: ringDiameter, height: ringDiameter)
            .rotationEffect(.degrees(isSpinning ? baseAngle + 360 : baseAngle))
            .animation(
                isSpinning
                    ? Animation.linear(duration: 1.15).repeatForever(autoreverses: false)
                    : nil,
                value: isSpinning
            )
            .task {
                // 等待一个极短渲染微拍，确保初始布局定位落稳后再启动循环旋转，防止动画泄漏到布局位移
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }
                isSpinning = true
            }
    }
}

/// 独立呼吸内圆子视图：在实心绿圆与空心绿环之间柔和交替，外环保持恒定描边
private struct BreathingReviewCoreView: View {
    let color: Color
    let coreDiameter: CGFloat

    @State private var isBreathing = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: coreDiameter, height: coreDiameter)
            .scaleEffect(isBreathing ? 0.68 : 1.0)
            .opacity(isBreathing ? 0.12 : 0.92)
            .animation(
                isBreathing
                    ? Animation.easeInOut(duration: 1.65).repeatForever(autoreverses: true)
                    : nil,
                value: isBreathing
            )
            .task {
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }
                isBreathing = true
            }
    }
}

// MARK: - UltronPalette Task Status Semantic Tokens

/// 仅通过 `extension UltronPalette` 提供本组件语义色板，不修改 `App/DesignSystem.swift`
extension UltronPalette {
    /// 进行中旋转指示器的闭合底轨圆环色
    var taskRunningTrack: Color {
        tertiaryInk.opacity(isDark ? 0.30 : 0.24)
    }

    /// 进行中旋转扫弧与「进行中」状态前缀的沉静蓝灰色（浅色融合 duetLinkBlue 与中性灰，深色对齐 duetLinkBlue）
    var taskRunningArc: Color {
        isDark
            ? duetLinkBlue
            : Color(red: 0.290, green: 0.455, blue: 0.680)
    }

    /// 进行中状态胶囊的浅洗底色
    var taskRunningWash: Color {
        taskRunningArc.opacity(isDark ? 0.18 : 0.10)
    }

    /// 任务详情步骤行 270° 开口旋转弧的中性灰绿色
    var taskStepOpenArc: Color {
        isDark
            ? secondaryInk.opacity(0.92)
            : Color(red: 0.306, green: 0.353, blue: 0.345)
    }

    /// 待审阅（产稿待阅）与完成瞬态的翠绿色（与 `DuetDocumentStyle.emerald` 同值）
    var taskReviewEmerald: Color {
        isDark
            ? Color(red: 0.30, green: 0.74, blue: 0.57)
            : Color(red: 0.19, green: 0.56, blue: 0.42)
    }

    /// 待审阅（需要您输入 / 待确认）静态空心环的暖琥珀棕色（与 `DuetDocumentStyle.reviewBrown` 同值）
    var taskNeedsInputAmber: Color {
        isDark
            ? Color(red: 0.85, green: 0.67, blue: 0.38)
            : Color(red: 0.54, green: 0.39, blue: 0.16)
    }

    /// 普通静态待办空心环色
    var taskTodoRing: Color {
        tertiaryInk.opacity(isDark ? 0.42 : 0.36)
    }

    /// 星标静态待办空心环色
    var taskStarredTodoRing: Color {
        Color.amberWarm.opacity(isDark ? 0.75 : 0.65)
    }

    /// 已解决状态的静态圆框色
    var taskResolvedRing: Color {
        tertiaryInk.opacity(0.55)
    }

    /// 已解决状态的居中细对勾色
    var taskResolvedCheck: Color {
        tertiaryInk.opacity(0.78)
    }
}
#endif
