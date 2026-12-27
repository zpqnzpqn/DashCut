import AppKit
import CoreGraphics
import DashCutCore
import SwiftUI

/// Pure SwiftUI interactive image annotation editor for captured dashcam frames.
@MainActor
public struct AnnotationCanvasView: View {
    public let frame: CapturedFrame?
    public let sourceImage: NSImage?
    @Binding public var editState: ImageEditState
    public let canUndo: Bool
    public let canRedo: Bool
    public let timestampPreviewText: String?
    public let defaultTimestampDate: Date?
    public let onCommitEdit: (ImageEditState) -> Void
    public let onUndo: () -> Void
    public let onRedo: () -> Void

    private static let canvasBackground = Color(nsColor: .underPageBackgroundColor)
    private static let toolbarBackground = Color(nsColor: .windowBackgroundColor)
    private static let inspectorBackground = Color(nsColor: .controlBackgroundColor)
    private static let canvasCoordinateSpace = "DashCutAnnotationCanvasSpace"

    @State private var selection: CanvasSelection?
    @State private var isCropMode: Bool = false
    @State private var isPlacingCallout: Bool = false
    @State private var calloutDraftRect: NormalizedRect?
    @State private var isViewVisible: Bool = false

    // Snapshots captured at drag start so normalized deltas never drift or jitter.
    @State private var dragStartRect: NormalizedRect?
    @State private var dragStartPoints: (start: NormalizedPoint, end: NormalizedPoint)?
    @State private var dragStartCalloutPair: (source: NormalizedRect, target: NormalizedRect)?

    public init(
        frame: CapturedFrame?,
        sourceImage: NSImage?,
        editState: Binding<ImageEditState>,
        canUndo: Bool,
        canRedo: Bool,
        timestampPreviewText: String? = nil,
        defaultTimestampDate: Date? = nil,
        onCommitEdit: @escaping (ImageEditState) -> Void,
        onUndo: @escaping () -> Void,
        onRedo: @escaping () -> Void
    ) {
        self.frame = frame
        self.sourceImage = sourceImage
        self._editState = editState
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.timestampPreviewText = timestampPreviewText
        self.defaultTimestampDate = defaultTimestampDate
        self.onCommitEdit = onCommitEdit
        self.onUndo = onUndo
        self.onRedo = onRedo
    }

    public var body: some View {
        VStack(spacing: 0) {
            topToolbar

            if sourceImage != nil && editState.showTimestampWatermark {
                watermarkEditorBar
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if isPlacingCallout {
                calloutPlacementBanner
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if hasInspectorContent {
                inspectorBar
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            canvasArea
        }
        .background(Self.canvasBackground)
        .background(
            AnnotationKeyDownMonitor(isEnabled: isViewVisible && sourceImage != nil) { event in
                handleKeyDown(event)
            }
        )
        .onAppear {
            isViewVisible = true
        }
        .onDisappear {
            isViewVisible = false
        }
        .onExitCommand {
            if isPlacingCallout {
                cancelCalloutPlacement()
            }
        }
        .onChange(of: frame?.id) { _, _ in
            selection = nil
            isCropMode = false
            isPlacingCallout = false
            calloutDraftRect = nil
            dragStartRect = nil
            dragStartPoints = nil
            dragStartCalloutPair = nil
        }
        .onChange(of: editState) { _, newValue in
            validateSelection(against: newValue)
        }
    }

    // MARK: - Top Editing Toolbar

    private var topToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    toggleCalloutPlacementMode()
                } label: {
                    Label(
                        isPlacingCallout ? "點選要放大的區域…（取消）" : "+ 車牌泡泡框",
                        systemImage: isPlacingCallout ? "xmark.circle.fill" : "magnifyingglass.circle.fill"
                    )
                    .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(isPlacingCallout ? .orange : .red)
                .controlSize(.small)
                .disabled(sourceImage == nil)
                .help("點選或拖曳建立車牌泡泡框 (B)")

                Divider()
                    .frame(height: 18)

                Button {
                    toggleCropMode()
                } label: {
                    Label("裁切", systemImage: "crop")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .tint(isCropMode || editState.cropRect != nil ? .accentColor : .secondary)
                .controlSize(.small)
                .disabled(sourceImage == nil)
                .help("開關裁切模式 (K)")

                if editState.cropRect != nil {
                    Button("重設裁切") {
                        resetCrop()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("重設裁切範圍 (選取裁切框後按 ⌫ / ⌦)")
                }

                Divider()
                    .frame(height: 18)

                Button {
                    addRectangleAnnotation()
                } label: {
                    Label("+ 紅框", systemImage: "rectangle")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(sourceImage == nil)
                .help("新增重點紅框 (R)")

                Button {
                    addArrowAnnotation()
                } label: {
                    Label("+ 箭頭", systemImage: "arrow.up.right")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(sourceImage == nil)
                .help("新增指向箭頭 (A)")

                Button {
                    addMosaicAnnotation()
                } label: {
                    Label("+ 馬賽克", systemImage: "checkerboard.rectangle")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(sourceImage == nil)
                .help("新增隱私馬賽克 (M)")

                Divider()
                    .frame(height: 18)

                Button {
                    toggleTimestampWatermark()
                } label: {
                    Label("時間浮水印", systemImage: editState.showTimestampWatermark ? "clock.badge.checkmark" : "clock")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .tint(editState.showTimestampWatermark ? .accentColor : .secondary)
                .controlSize(.small)
                .disabled(sourceImage == nil)
                .help("開關時間浮水印 (T)")

                Divider()
                    .frame(height: 18)

                HStack(spacing: 4) {
                    Button {
                        onUndo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!canUndo)
                    .help("復原 (⌘Z)")
                    .keyboardShortcut("z", modifiers: .command)

                    Button {
                        onRedo()
                    } label: {
                        Image(systemName: "arrow.uturn.forward")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!canRedo)
                    .help("重做 (⇧⌘Z)")
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Self.toolbarBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 1)
        }
    }

    // MARK: - Timestamp Watermark Editor Bar

    private var watermarkEditorBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Label("時間浮水印", systemImage: "clock")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                DatePicker(
                    "",
                    selection: watermarkDateBinding,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .labelsHidden()
                .datePickerStyle(.field)
                .controlSize(.small)
                .help("調整時間浮水印日期與時分")

                HStack(spacing: 3) {
                    watermarkOffsetButton(title: "-10s", seconds: -10)
                    watermarkOffsetButton(title: "-1s", seconds: -1)
                    watermarkOffsetButton(title: "+1s", seconds: 1)
                    watermarkOffsetButton(title: "+10s", seconds: 10)
                }

                Divider()
                    .frame(height: 16)

                TextField(
                    formattedWatermarkDate(effectiveWatermarkDate),
                    text: watermarkTextBinding
                )
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .font(.system(size: 12, design: .monospaced))
                .frame(width: 185)
                .help("直接修正顯示文字，例：2026-12-27 07:58:13")
                .onSubmit {
                    onCommitEdit(editState)
                }

                Button("重設時間") {
                    resetWatermarkCustomization()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(editState.customWatermarkDate == nil && editState.customWatermarkText == nil)
                .help("重設為原始擷取時間")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(Self.inspectorBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 1)
        }
    }

    private func watermarkOffsetButton(title: String, seconds: TimeInterval) -> some View {
        Button(title) {
            shiftWatermarkDate(by: seconds)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .help("微調時間 \(title)")
    }

    private var watermarkDateBinding: Binding<Date> {
        Binding(
            get: { effectiveWatermarkDate },
            set: { newDate in
                editState.customWatermarkDate = newDate
                editState.customWatermarkText = nil
                onCommitEdit(editState)
            }
        )
    }

    private var watermarkTextBinding: Binding<String> {
        Binding(
            get: { editState.customWatermarkText ?? "" },
            set: { newValue in
                editState.customWatermarkText = newValue.isEmpty ? nil : newValue
                onCommitEdit(editState)
            }
        )
    }

    private func shiftWatermarkDate(by seconds: TimeInterval) {
        let updatedDate = effectiveWatermarkDate.addingTimeInterval(seconds)
        editState.customWatermarkDate = updatedDate
        editState.customWatermarkText = nil
        onCommitEdit(editState)
    }

    private func resetWatermarkCustomization() {
        guard editState.customWatermarkDate != nil || editState.customWatermarkText != nil else { return }
        editState.customWatermarkDate = nil
        editState.customWatermarkText = nil
        onCommitEdit(editState)
    }

    private func formattedWatermarkDate(_ date: Date) -> String {
        let state = ImageEditState(customWatermarkDate: date)
        return state.resolvedWatermarkText(defaultDate: date)
    }

    // MARK: - Callout Placement Banner

    private var calloutPlacementBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "viewfinder")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)

            Text("請在圖片上點擊或拖曳框選要放大的車牌位置（按 Esc 取消）")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)

            Spacer(minLength: 0)

            Button("取消") {
                cancelCalloutPlacement()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("取消建立車牌泡泡框 (Esc)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.14))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.orange.opacity(0.35))
                .frame(height: 1)
        }
    }

    // MARK: - Quick Inspector Bar

    private var hasInspectorContent: Bool {
        switch selection {
        case .callout(let id):
            return editState.callouts.contains(where: { $0.id == id })
        case .shape(let id):
            return editState.shapes.contains(where: { $0.id == id })
        case .mosaic(let id):
            return editState.mosaics.contains(where: { $0.id == id })
        case .crop, .none:
            return false
        }
    }

    @ViewBuilder
    private var inspectorBar: some View {
        HStack(spacing: 14) {
            switch selection {
            case .callout(let id):
                if let index = editState.callouts.firstIndex(where: { $0.id == id }) {
                    calloutInspectorContent(index: index)
                }
            case .shape(let id):
                if let index = editState.shapes.firstIndex(where: { $0.id == id }) {
                    shapeInspectorContent(index: index)
                }
            case .mosaic(let id):
                if let index = editState.mosaics.firstIndex(where: { $0.id == id }) {
                    mosaicInspectorContent(index: index)
                }
            case .crop, .none:
                EmptyView()
            }

            Spacer(minLength: 0)

            Button(role: .destructive) {
                deleteSelectedAnnotation()
            } label: {
                Label("刪除", systemImage: "trash")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .controlSize(.small)
            .help("刪除選取的標註 (⌫ / ⌦)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Self.inspectorBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 1)
        }
    }

    private func calloutInspectorContent(index: Int) -> some View {
        let callout = editState.callouts[index]

        return HStack(spacing: 12) {
            Text("車牌泡泡框")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 4) {
                shapeToggleButton(
                    title: "圓角矩形",
                    systemImage: "rectangle.roundedtop",
                    isSelected: callout.shape == .roundedRect
                ) {
                    editState.callouts[index].shape = .roundedRect
                    onCommitEdit(editState)
                }

                shapeToggleButton(
                    title: "圓形",
                    systemImage: "circle",
                    isSelected: callout.shape == .circle
                ) {
                    editState.callouts[index].shape = .circle
                    onCommitEdit(editState)
                }
            }

            Divider()
                .frame(height: 16)

            colorSwatchPicker(selectedColor: callout.borderColor) { color in
                editState.callouts[index].borderColor = color
                onCommitEdit(editState)
            }

            Divider()
                .frame(height: 16)

            Toggle(isOn: Binding(
                get: { editState.callouts[index].sharpenEnabled },
                set: { newValue in
                    editState.callouts[index].sharpenEnabled = newValue
                    onCommitEdit(editState)
                }
            )) {
                Text("銳化")
                    .font(.system(size: 12, weight: .medium))
            }
            .toggleStyle(.checkbox)
            .controlSize(.small)
        }
    }

    private func shapeInspectorContent(index: Int) -> some View {
        let shape = editState.shapes[index]

        return HStack(spacing: 12) {
            Text(shape.kind == .rectangle ? "重點紅框" : "指向箭頭")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            colorSwatchPicker(selectedColor: shape.color) { color in
                editState.shapes[index].color = color
                onCommitEdit(editState)
            }
        }
    }

    private func mosaicInspectorContent(index: Int) -> some View {
        HStack(spacing: 12) {
            Text("隱私馬賽克")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            Text("拖曳移動或拉動四角調整範圍")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
    }

    private func shapeToggleButton(
        title: String,
        systemImage: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 11, weight: .medium))
        }
        .buttonStyle(.bordered)
        .tint(isSelected ? .accentColor : .secondary)
        .controlSize(.small)
    }

    private func colorSwatchPicker(
        selectedColor: AnnotationColor,
        onSelect: @escaping (AnnotationColor) -> Void
    ) -> some View {
        HStack(spacing: 6) {
            ForEach(AnnotationColor.allCases) { color in
                Button {
                    onSelect(color)
                } label: {
                    Circle()
                        .fill(color.swiftUIColor)
                        .frame(width: 16, height: 16)
                        .overlay {
                            Circle()
                                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                        }
                        .padding(2)
                        .overlay {
                            if selectedColor == color {
                                Circle()
                                    .strokeBorder(Color.primary, lineWidth: 1.5)
                            }
                        }
                        .shadow(color: .black.opacity(0.18), radius: 1, x: 0, y: 0.5)
                }
                .buttonStyle(.plain)
                .help(color.localizedName)
            }
        }
    }

    // MARK: - Interactive Canvas

    private var canvasArea: some View {
        GeometryReader { proxy in
            if let sourceImage {
                let imageSize = resolvedImageSize(for: sourceImage)
                let fittedRect = CanvasLayoutMath.fittedImageRect(
                    imageSize: imageSize,
                    in: proxy.size,
                    padding: 20
                )
                let sourceCGImage = extractCGImage(from: sourceImage)

                ZStack(alignment: .topLeading) {
                    // Tap outside annotations to clear selection.
                    Self.canvasBackground
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selection = nil
                        }

                    ZStack(alignment: .topLeading) {
                        // 1. Base captured frame image
                        Image(nsImage: sourceImage)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: fittedRect.width, height: fittedRect.height)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selection = nil
                            }

                        // 2. Privacy mosaics
                        ForEach(Array(editState.mosaics.enumerated()), id: \.element.id) { index, mosaic in
                            mosaicLayer(
                                mosaic: mosaic,
                                index: index,
                                sourceCGImage: sourceCGImage,
                                canvasSize: fittedRect.size
                            )
                        }

                        // 3. Crop scrim & interactive overlay
                        if let cropRect = editState.cropRect {
                            cropLayer(cropRect: cropRect, canvasSize: fittedRect.size)
                        }

                        // 4. Shape annotations (rectangles & arrows)
                        ForEach(Array(editState.shapes.enumerated()), id: \.element.id) { index, shape in
                            shapeLayer(
                                shape: shape,
                                index: index,
                                canvasSize: fittedRect.size
                            )
                        }

                        // 5. Magnifier callouts (connector + source box + live magnified bubble)
                        ForEach(Array(editState.callouts.enumerated()), id: \.element.id) { index, callout in
                            calloutLayer(
                                callout: callout,
                                index: index,
                                sourceCGImage: sourceCGImage,
                                canvasSize: fittedRect.size
                            )
                        }

                        // 6. Optional timestamp watermark preview
                        if editState.showTimestampWatermark, let badgeText = resolvedTimestampText {
                            timestampWatermarkOverlay(text: badgeText, canvasSize: fittedRect.size)
                        }

                        // 7. Interactive click/drag callout placement overlay
                        if isPlacingCallout {
                            calloutPlacementOverlay(canvasSize: fittedRect.size)
                        }
                    }
                    .frame(width: fittedRect.width, height: fittedRect.height, alignment: .topLeading)
                    .offset(x: fittedRect.minX, y: fittedRect.minY)
                    .shadow(color: .black.opacity(0.32), radius: 10, x: 0, y: 4)
                }
                .coordinateSpace(name: Self.canvasCoordinateSpace)
            } else {
                emptyCanvasPlaceholder
            }
        }
    }

    private var emptyCanvasPlaceholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)
            Text("尚未選擇截圖畫面")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
            Text("從影片擷取畫面後，即可新增車牌泡泡框、紅框、箭頭或馬賽克")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Self.canvasBackground)
    }

    // MARK: - Magnifier Callout Layer

    @ViewBuilder
    private func calloutLayer(
        callout: MagnifierCallout,
        index: Int,
        sourceCGImage: CGImage?,
        canvasSize: CGSize
    ) -> some View {
        let isSelected = selection == .callout(callout.id)
        let sourcePixelRect = AnnotationGeometry.pixelRect(
            from: callout.sourceRect,
            imageSize: canvasSize,
            origin: .topLeft
        )
        let targetPixelRect = AnnotationGeometry.pixelRect(
            from: callout.targetRect,
            imageSize: canvasSize,
            origin: .topLeft
        )
        let cornerRadius = AnnotationGeometry.calloutCornerRadius(
            for: targetPixelRect,
            shape: callout.shape
        )
        let strokeColor = callout.borderColor.swiftUIColor
        let strokeWidth = max(2.0, CGFloat(callout.lineWidth))

        ZStack(alignment: .topLeading) {
            // Connector line between source rect edge and target bubble edge
            if let segment = AnnotationGeometry.connectorSegment(
                from: sourcePixelRect,
                to: targetPixelRect,
                targetShape: callout.shape,
                targetCornerRadius: cornerRadius
            ) {
                Path { path in
                    path.move(to: segment.start)
                    path.addLine(to: segment.end)
                }
                .stroke(
                    strokeColor,
                    style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)
                )
                .shadow(color: .black.opacity(0.6), radius: 2, x: 0, y: 1)
                .allowsHitTesting(false)
            }

            // Source Box (independently draggable & resizable)
            Rectangle()
                .fill(Color.white.opacity(0.001))
                .overlay {
                    Rectangle()
                        .strokeBorder(strokeColor, lineWidth: max(2.0, strokeWidth * 0.85))
                }
                .shadow(color: .black.opacity(0.55), radius: 2, x: 0, y: 1)
                .frame(width: max(sourcePixelRect.width, 4), height: max(sourcePixelRect.height, 4))
                .contentShape(Rectangle())
                .onTapGesture {
                    selection = .callout(callout.id)
                }
                .gesture(
                    rectMoveGesture(
                        canvasSize: canvasSize,
                        onStartSelect: { selection = .callout(callout.id) },
                        currentRect: { editState.callouts.indices.contains(index) ? editState.callouts[index].sourceRect : callout.sourceRect },
                        updateRect: { newRect in
                            guard editState.callouts.indices.contains(index) else { return }
                            editState.callouts[index].sourceRect = newRect
                        }
                    )
                )
                .offset(x: sourcePixelRect.minX, y: sourcePixelRect.minY)

            if isSelected {
                calloutSourceResizeHandles(
                    calloutID: callout.id,
                    index: index,
                    pixelRect: sourcePixelRect,
                    accentColor: strokeColor,
                    canvasSize: canvasSize
                )
            }

            // Target Magnified Bubble (independently draggable & aspect-locked resizable)
            MagnifierBubbleContentView(
                sourceCGImage: sourceCGImage,
                sourceRect: callout.sourceRect,
                shape: callout.shape,
                cornerRadius: cornerRadius,
                sharpenEnabled: callout.sharpenEnabled
            )
            .overlay {
                calloutBorderShape(shape: callout.shape, cornerRadius: cornerRadius)
                    .stroke(strokeColor, lineWidth: strokeWidth)
            }
            .shadow(color: .black.opacity(0.65), radius: 8, x: 0, y: 3)
            .frame(width: max(targetPixelRect.width, 8), height: max(targetPixelRect.height, 8))
            .contentShape(Rectangle())
            .onTapGesture {
                selection = .callout(callout.id)
            }
            .gesture(
                rectMoveGesture(
                    canvasSize: canvasSize,
                    onStartSelect: { selection = .callout(callout.id) },
                    currentRect: { editState.callouts.indices.contains(index) ? editState.callouts[index].targetRect : callout.targetRect },
                    updateRect: { newRect in
                        guard editState.callouts.indices.contains(index) else { return }
                        editState.callouts[index].targetRect = newRect
                    }
                )
            )
            .offset(x: targetPixelRect.minX, y: targetPixelRect.minY)

            if isSelected {
                calloutTargetResizeHandles(
                    calloutID: callout.id,
                    index: index,
                    pixelRect: targetPixelRect,
                    accentColor: strokeColor,
                    canvasSize: canvasSize
                )
            }
        }
    }

    private func calloutBorderShape(shape: CalloutShape, cornerRadius: CGFloat) -> AnyShape {
        switch shape {
        case .roundedRect:
            AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        case .circle:
            AnyShape(Ellipse())
        }
    }

    // MARK: - Shape Annotation Layer

    @ViewBuilder
    private func shapeLayer(
        shape: ShapeAnnotation,
        index: Int,
        canvasSize: CGSize
    ) -> some View {
        let isSelected = selection == .shape(shape.id)
        let color = shape.color.swiftUIColor
        let lineWidth = max(2.0, CGFloat(shape.lineWidth))

        switch shape.kind {
        case .rectangle:
            let normRect = normalizedRect(from: shape.startPoint, to: shape.endPoint)
            let pixelRect = AnnotationGeometry.pixelRect(
                from: normRect,
                imageSize: canvasSize,
                origin: .topLeft
            )

            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Color.white.opacity(0.001))
                    .overlay {
                        Rectangle()
                            .strokeBorder(color, lineWidth: lineWidth)
                    }
                    .shadow(color: .black.opacity(0.45), radius: 2, x: 0, y: 1)
                    .frame(width: max(pixelRect.width, 6), height: max(pixelRect.height, 6))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selection = .shape(shape.id)
                    }
                    .gesture(
                        rectMoveGesture(
                            canvasSize: canvasSize,
                            onStartSelect: { selection = .shape(shape.id) },
                            currentRect: {
                                guard editState.shapes.indices.contains(index) else { return normRect }
                                let s = editState.shapes[index]
                                return normalizedRect(from: s.startPoint, to: s.endPoint)
                            },
                            updateRect: { updated in
                                guard editState.shapes.indices.contains(index) else { return }
                                editState.shapes[index].startPoint = NormalizedPoint(x: updated.minX, y: updated.minY)
                                editState.shapes[index].endPoint = NormalizedPoint(x: updated.maxX, y: updated.maxY)
                            }
                        )
                    )
                    .offset(x: pixelRect.minX, y: pixelRect.minY)

                if isSelected {
                    cornerResizeHandles(
                        pixelRect: pixelRect,
                        accentColor: color,
                        canvasSize: canvasSize,
                        minSize: 0.03,
                        onStartSelect: { selection = .shape(shape.id) },
                        currentRect: {
                            guard editState.shapes.indices.contains(index) else { return normRect }
                            let s = editState.shapes[index]
                            return normalizedRect(from: s.startPoint, to: s.endPoint)
                        },
                        updateRect: { updated in
                            guard editState.shapes.indices.contains(index) else { return }
                            editState.shapes[index].startPoint = NormalizedPoint(x: updated.minX, y: updated.minY)
                            editState.shapes[index].endPoint = NormalizedPoint(x: updated.maxX, y: updated.maxY)
                        }
                    )
                }
            }

        case .arrow:
            let p1 = AnnotationGeometry.pixelPoint(from: shape.startPoint, imageSize: canvasSize, origin: .topLeft)
            let p2 = AnnotationGeometry.pixelPoint(from: shape.endPoint, imageSize: canvasSize, origin: .topLeft)
            let bounds = CGRect(
                x: min(p1.x, p2.x) - 14,
                y: min(p1.y, p2.y) - 14,
                width: max(abs(p2.x - p1.x) + 28, 28),
                height: max(abs(p2.y - p1.y) + 28, 28)
            )

            ZStack(alignment: .topLeading) {
                ArrowAnnotationGraphic(
                    start: p1,
                    end: p2,
                    color: color,
                    lineWidth: lineWidth
                )
                .allowsHitTesting(false)

                // Invisible hit box for dragging the whole arrow
                Rectangle()
                    .fill(Color.white.opacity(0.001))
                    .frame(width: bounds.width, height: bounds.height)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selection = .shape(shape.id)
                    }
                    .gesture(
                        arrowMoveGesture(
                            index: index,
                            shapeID: shape.id,
                            canvasSize: canvasSize
                        )
                    )
                    .offset(x: bounds.minX, y: bounds.minY)

                if isSelected {
                    ResizeHandleView(accentColor: color)
                        .gesture(
                            arrowEndpointGesture(
                                index: index,
                                shapeID: shape.id,
                                isStart: true,
                                canvasSize: canvasSize
                            )
                        )
                        .offset(x: p1.x - 12, y: p1.y - 12)

                    ResizeHandleView(accentColor: color)
                        .gesture(
                            arrowEndpointGesture(
                                index: index,
                                shapeID: shape.id,
                                isStart: false,
                                canvasSize: canvasSize
                            )
                        )
                        .offset(x: p2.x - 12, y: p2.y - 12)
                }
            }
        }
    }

    // MARK: - Mosaic Layer

    @ViewBuilder
    private func mosaicLayer(
        mosaic: MosaicRect,
        index: Int,
        sourceCGImage: CGImage?,
        canvasSize: CGSize
    ) -> some View {
        let isSelected = selection == .mosaic(mosaic.id)
        let pixelRect = AnnotationGeometry.pixelRect(
            from: mosaic.rect,
            imageSize: canvasSize,
            origin: .topLeft
        )

        ZStack(alignment: .topLeading) {
            MosaicPreviewView(
                sourceCGImage: sourceCGImage,
                rect: mosaic.rect,
                blockScale: mosaic.blockScale,
                isSelected: isSelected
            )
            .frame(width: max(pixelRect.width, 8), height: max(pixelRect.height, 8))
            .contentShape(Rectangle())
            .onTapGesture {
                selection = .mosaic(mosaic.id)
            }
            .gesture(
                rectMoveGesture(
                    canvasSize: canvasSize,
                    onStartSelect: { selection = .mosaic(mosaic.id) },
                    currentRect: { editState.mosaics.indices.contains(index) ? editState.mosaics[index].rect : mosaic.rect },
                    updateRect: { newRect in
                        guard editState.mosaics.indices.contains(index) else { return }
                        editState.mosaics[index].rect = newRect
                    }
                )
            )
            .offset(x: pixelRect.minX, y: pixelRect.minY)

            if isSelected {
                cornerResizeHandles(
                    pixelRect: pixelRect,
                    accentColor: .accentColor,
                    canvasSize: canvasSize,
                    minSize: 0.03,
                    onStartSelect: { selection = .mosaic(mosaic.id) },
                    currentRect: { editState.mosaics.indices.contains(index) ? editState.mosaics[index].rect : mosaic.rect },
                    updateRect: { newRect in
                        guard editState.mosaics.indices.contains(index) else { return }
                        editState.mosaics[index].rect = newRect
                    }
                )
            }
        }
    }

    // MARK: - Crop Layer

    @ViewBuilder
    private func cropLayer(cropRect: NormalizedRect, canvasSize: CGSize) -> some View {
        let pixelRect = AnnotationGeometry.pixelRect(
            from: cropRect,
            imageSize: canvasSize,
            origin: .topLeft
        )

        ZStack(alignment: .topLeading) {
            // Dimmed area outside crop
            CropScrimShape(cutout: pixelRect)
                .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                .frame(width: canvasSize.width, height: canvasSize.height)
                .allowsHitTesting(false)

            // Crop frame border + optional rule-of-thirds grid
            ZStack {
                Color.white.opacity(0.001)

                if isCropMode {
                    Path { path in
                        let thirdW = pixelRect.width / 3.0
                        let thirdH = pixelRect.height / 3.0
                        for i in 1...2 {
                            let x = thirdW * CGFloat(i)
                            path.move(to: CGPoint(x: x, y: 0))
                            path.addLine(to: CGPoint(x: x, y: pixelRect.height))
                            let y = thirdH * CGFloat(i)
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: pixelRect.width, y: y))
                        }
                    }
                    .stroke(Color.white.opacity(0.32), lineWidth: 1)
                }

                Rectangle()
                    .strokeBorder(Color.white, lineWidth: isCropMode ? 2 : 1.5)
            }
            .frame(width: max(pixelRect.width, 8), height: max(pixelRect.height, 8))
            .contentShape(Rectangle())
            .allowsHitTesting(isCropMode)
            .gesture(
                rectMoveGesture(
                    canvasSize: canvasSize,
                    onStartSelect: { selection = .crop },
                    currentRect: { editState.cropRect ?? cropRect },
                    updateRect: { newRect in
                        editState.cropRect = newRect
                    }
                )
            )
            .offset(x: pixelRect.minX, y: pixelRect.minY)

            if isCropMode {
                cornerResizeHandles(
                    pixelRect: pixelRect,
                    accentColor: .accentColor,
                    canvasSize: canvasSize,
                    minSize: 0.10,
                    onStartSelect: { selection = .crop },
                    currentRect: { editState.cropRect ?? cropRect },
                    updateRect: { newRect in
                        editState.cropRect = newRect
                    }
                )
            }
        }
    }

    // MARK: - Timestamp Watermark Preview

    private func timestampWatermarkOverlay(text: String, canvasSize: CGSize) -> some View {
        let referenceRect: CGRect
        if let cropRect = editState.cropRect {
            referenceRect = AnnotationGeometry.pixelRect(
                from: cropRect,
                imageSize: canvasSize,
                origin: .topLeft
            )
        } else {
            referenceRect = CGRect(origin: .zero, size: canvasSize)
        }

        let fontSize = max(11.0, min(16.0, referenceRect.height * 0.028))

        return Text(text)
            .font(.system(size: fontSize, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.black.opacity(0.68))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
            )
            .frame(
                width: max(referenceRect.width - 20, 40),
                height: max(referenceRect.height - 20, 24),
                alignment: .bottomTrailing
            )
            .offset(x: referenceRect.minX + 10, y: referenceRect.minY + 10)
            .allowsHitTesting(false)
    }

    // MARK: - Callout Placement Overlay

    @ViewBuilder
    private func calloutPlacementOverlay(canvasSize: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Color.white.opacity(0.001)
                .frame(width: canvasSize.width, height: canvasSize.height)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in
                            guard canvasSize.width > 0, canvasSize.height > 0 else { return }
                            let distance = hypot(
                                value.location.x - value.startLocation.x,
                                value.location.y - value.startLocation.y
                            )
                            if distance >= 4 {
                                calloutDraftRect = normalizedDraftRect(
                                    from: value.startLocation,
                                    to: value.location,
                                    in: canvasSize
                                )
                            } else {
                                calloutDraftRect = nil
                            }
                        }
                        .onEnded { value in
                            guard canvasSize.width > 0, canvasSize.height > 0 else {
                                cancelCalloutPlacement()
                                return
                            }
                            let distance = hypot(
                                value.location.x - value.startLocation.x,
                                value.location.y - value.startLocation.y
                            )
                            let sourceRect: NormalizedRect
                            if distance < 10 {
                                let centerX = min(max(Double(value.location.x / canvasSize.width), 0.0), 1.0)
                                let centerY = min(max(Double(value.location.y / canvasSize.height), 0.0), 1.0)
                                let defaultWidth = 0.14
                                let defaultHeight = 0.08
                                let originX = min(max(centerX - defaultWidth / 2.0, 0.0), 1.0 - defaultWidth)
                                let originY = min(max(centerY - defaultHeight / 2.0, 0.0), 1.0 - defaultHeight)
                                sourceRect = NormalizedRect(
                                    x: originX,
                                    y: originY,
                                    width: defaultWidth,
                                    height: defaultHeight
                                )
                            } else {
                                let rawRect = normalizedDraftRect(
                                    from: value.startLocation,
                                    to: value.location,
                                    in: canvasSize
                                )
                                sourceRect = rawRect.clamped(minSize: 0.03)
                            }
                            commitPlacedCallout(sourceRect: sourceRect)
                        }
                )

            if let draftRect = calloutDraftRect {
                let pixelRect = AnnotationGeometry.pixelRect(
                    from: draftRect,
                    imageSize: canvasSize,
                    origin: .topLeft
                )
                Rectangle()
                    .fill(Color.red.opacity(0.12))
                    .overlay {
                        Rectangle()
                            .strokeBorder(
                                Color.red,
                                style: StrokeStyle(lineWidth: 2, dash: [6, 4])
                            )
                    }
                    .frame(width: max(pixelRect.width, 2), height: max(pixelRect.height, 2))
                    .offset(x: pixelRect.minX, y: pixelRect.minY)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Shared Corner Handles & Gestures

    @ViewBuilder
    private func calloutSourceResizeHandles(
        calloutID: UUID,
        index: Int,
        pixelRect: CGRect,
        accentColor: Color,
        canvasSize: CGSize
    ) -> some View {
        ForEach(ResizeCorner.allCases, id: \.self) { corner in
            let handlePoint = cornerPosition(for: corner, in: pixelRect)
            ResizeHandleView(accentColor: accentColor)
                .gesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.canvasCoordinateSpace))
                        .onChanged { value in
                            guard canvasSize.width > 0, canvasSize.height > 0,
                                  editState.callouts.indices.contains(index) else { return }
                            if dragStartCalloutPair == nil {
                                selection = .callout(calloutID)
                                let current = editState.callouts[index]
                                dragStartCalloutPair = (current.sourceRect, current.targetRect)
                            }
                            guard let initial = dragStartCalloutPair else { return }
                            let dx = Double(value.translation.width / canvasSize.width)
                            let dy = Double(value.translation.height / canvasSize.height)
                            let resizedSource = corner.resized(
                                rect: initial.source,
                                deltaX: dx,
                                deltaY: dy,
                                minSize: 0.025
                            )
                            let scale = min(max(initial.target.width / max(initial.source.width, 0.001), 1.2), 5.0)
                            editState.callouts[index].sourceRect = resizedSource
                            editState.callouts[index].targetRect = CanvasLayoutMath.syncedTargetRect(
                                for: resizedSource,
                                previousTarget: initial.target,
                                scale: scale
                            )
                        }
                        .onEnded { _ in
                            dragStartCalloutPair = nil
                            onCommitEdit(editState)
                        }
                )
                .offset(x: handlePoint.x - 12, y: handlePoint.y - 12)
        }
    }

    @ViewBuilder
    private func calloutTargetResizeHandles(
        calloutID: UUID,
        index: Int,
        pixelRect: CGRect,
        accentColor: Color,
        canvasSize: CGSize
    ) -> some View {
        ForEach(ResizeCorner.allCases, id: \.self) { corner in
            let handlePoint = cornerPosition(for: corner, in: pixelRect)
            ResizeHandleView(accentColor: accentColor)
                .gesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.canvasCoordinateSpace))
                        .onChanged { value in
                            guard canvasSize.width > 0, canvasSize.height > 0,
                                  editState.callouts.indices.contains(index) else { return }
                            if dragStartCalloutPair == nil {
                                selection = .callout(calloutID)
                                let current = editState.callouts[index]
                                dragStartCalloutPair = (current.sourceRect, current.targetRect)
                            }
                            guard let initial = dragStartCalloutPair else { return }
                            let dx = Double(value.translation.width / canvasSize.width)
                            let dy = Double(value.translation.height / canvasSize.height)
                            let aspectRatio = initial.source.width / max(initial.source.height, 0.0001)
                            let minWidth = max(0.08, initial.source.width * 1.1)
                            let resizedTarget = CanvasLayoutMath.aspectLockedResizedRect(
                                initial: initial.target,
                                corner: corner,
                                deltaX: dx,
                                deltaY: dy,
                                aspectRatio: aspectRatio,
                                minWidth: minWidth
                            )
                            editState.callouts[index].targetRect = resizedTarget
                        }
                        .onEnded { _ in
                            dragStartCalloutPair = nil
                            onCommitEdit(editState)
                        }
                )
                .offset(x: handlePoint.x - 12, y: handlePoint.y - 12)
        }
    }

    @ViewBuilder
    private func cornerResizeHandles(
        pixelRect: CGRect,
        accentColor: Color,
        canvasSize: CGSize,
        minSize: Double,
        onStartSelect: @escaping () -> Void,
        currentRect: @escaping () -> NormalizedRect,
        updateRect: @escaping (NormalizedRect) -> Void
    ) -> some View {
        ForEach(ResizeCorner.allCases, id: \.self) { corner in
            let handlePoint = cornerPosition(for: corner, in: pixelRect)
            ResizeHandleView(accentColor: accentColor)
                .gesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.canvasCoordinateSpace))
                        .onChanged { value in
                            guard canvasSize.width > 0, canvasSize.height > 0 else { return }
                            if dragStartRect == nil {
                                onStartSelect()
                                dragStartRect = currentRect()
                            }
                            guard let initial = dragStartRect else { return }
                            let dx = Double(value.translation.width / canvasSize.width)
                            let dy = Double(value.translation.height / canvasSize.height)
                            let resized = corner.resized(
                                rect: initial,
                                deltaX: dx,
                                deltaY: dy,
                                minSize: minSize
                            )
                            updateRect(resized)
                        }
                        .onEnded { _ in
                            dragStartRect = nil
                            onCommitEdit(editState)
                        }
                )
                .offset(x: handlePoint.x - 12, y: handlePoint.y - 12)
        }
    }

    private func rectMoveGesture(
        canvasSize: CGSize,
        onStartSelect: @escaping () -> Void,
        currentRect: @escaping () -> NormalizedRect,
        updateRect: @escaping (NormalizedRect) -> Void
    ) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.canvasCoordinateSpace))
            .onChanged { value in
                guard canvasSize.width > 0, canvasSize.height > 0 else { return }
                if dragStartRect == nil {
                    onStartSelect()
                    dragStartRect = currentRect()
                }
                guard let initial = dragStartRect else { return }
                let dx = Double(value.translation.width / canvasSize.width)
                let dy = Double(value.translation.height / canvasSize.height)
                let moved = CanvasLayoutMath.translatedRect(initial, deltaX: dx, deltaY: dy)
                updateRect(moved)
            }
            .onEnded { _ in
                dragStartRect = nil
                onCommitEdit(editState)
            }
    }

    private func arrowMoveGesture(
        index: Int,
        shapeID: UUID,
        canvasSize: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.canvasCoordinateSpace))
            .onChanged { value in
                guard canvasSize.width > 0, canvasSize.height > 0,
                      editState.shapes.indices.contains(index) else { return }
                if dragStartPoints == nil {
                    selection = .shape(shapeID)
                    let current = editState.shapes[index]
                    dragStartPoints = (current.startPoint, current.endPoint)
                }
                guard let initial = dragStartPoints else { return }
                let rawDX = Double(value.translation.width / canvasSize.width)
                let rawDY = Double(value.translation.height / canvasSize.height)

                let minX = min(initial.start.x, initial.end.x)
                let maxX = max(initial.start.x, initial.end.x)
                let minY = min(initial.start.y, initial.end.y)
                let maxY = max(initial.start.y, initial.end.y)

                let dx = min(max(rawDX, -minX), 1.0 - maxX)
                let dy = min(max(rawDY, -minY), 1.0 - maxY)

                editState.shapes[index].startPoint = NormalizedPoint(
                    x: initial.start.x + dx,
                    y: initial.start.y + dy
                ).clamped()
                editState.shapes[index].endPoint = NormalizedPoint(
                    x: initial.end.x + dx,
                    y: initial.end.y + dy
                ).clamped()
            }
            .onEnded { _ in
                dragStartPoints = nil
                onCommitEdit(editState)
            }
    }

    private func arrowEndpointGesture(
        index: Int,
        shapeID: UUID,
        isStart: Bool,
        canvasSize: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.canvasCoordinateSpace))
            .onChanged { value in
                guard canvasSize.width > 0, canvasSize.height > 0,
                      editState.shapes.indices.contains(index) else { return }
                if dragStartPoints == nil {
                    selection = .shape(shapeID)
                    let current = editState.shapes[index]
                    dragStartPoints = (current.startPoint, current.endPoint)
                }
                guard let initial = dragStartPoints else { return }
                let dx = Double(value.translation.width / canvasSize.width)
                let dy = Double(value.translation.height / canvasSize.height)

                if isStart {
                    editState.shapes[index].startPoint = NormalizedPoint(
                        x: initial.start.x + dx,
                        y: initial.start.y + dy
                    ).clamped()
                } else {
                    editState.shapes[index].endPoint = NormalizedPoint(
                        x: initial.end.x + dx,
                        y: initial.end.y + dy
                    ).clamped()
                }
            }
            .onEnded { _ in
                dragStartPoints = nil
                onCommitEdit(editState)
            }
    }

    // MARK: - Actions

    private func toggleCalloutPlacementMode() {
        if isPlacingCallout {
            cancelCalloutPlacement()
        } else {
            isPlacingCallout = true
            calloutDraftRect = nil
            isCropMode = false
            if selection == .crop {
                selection = nil
            }
        }
    }

    private func cancelCalloutPlacement() {
        isPlacingCallout = false
        calloutDraftRect = nil
    }

    private func commitPlacedCallout(sourceRect: NormalizedRect) {
        let targetRect = smartTargetRect(for: sourceRect)
        let newCallout = MagnifierCallout(
            sourceRect: sourceRect,
            targetRect: targetRect,
            shape: .roundedRect,
            borderColor: .red,
            lineWidth: 3.0,
            sharpenEnabled: true,
            sharpenIntensity: 0.6
        )

        isPlacingCallout = false
        calloutDraftRect = nil
        isCropMode = false
        editState.callouts.append(newCallout)
        selection = .callout(newCallout.id)
        onCommitEdit(editState)
    }

    private func smartTargetRect(for sourceRect: NormalizedRect) -> NormalizedRect {
        let safeSourceW = max(sourceRect.width, 0.0001)
        let safeSourceH = max(sourceRect.height, 0.0001)

        // Uniform scale factor strictly preserving targetW / targetH == sourceRect.width / sourceRect.height
        var scale = 2.4
        let maxW = 0.56
        let maxH = 0.44
        if safeSourceW * scale > maxW || safeSourceH * scale > maxH {
            scale = min(maxW / safeSourceW, maxH / safeSourceH)
        }
        let maxExtent = 0.92
        if safeSourceW * scale > maxExtent || safeSourceH * scale > maxExtent {
            scale = min(maxExtent / safeSourceW, maxExtent / safeSourceH)
        }

        let targetWidth = safeSourceW * scale
        let targetHeight = safeSourceH * scale
        let gap = 0.06
        let margin = 0.02

        let sourceMidX = sourceRect.x + sourceRect.width / 2.0
        let targetX = min(
            max(sourceMidX - targetWidth / 2.0, margin),
            max(margin, 1.0 - targetWidth - margin)
        )

        let preferredAboveY = sourceRect.minY - gap - targetHeight
        let preferredBelowY = sourceRect.maxY + gap

        let targetY: Double
        if preferredAboveY >= margin {
            targetY = preferredAboveY
        } else if preferredBelowY + targetHeight <= 1.0 - margin {
            targetY = preferredBelowY
        } else {
            let spaceAbove = sourceRect.minY
            let spaceBelow = 1.0 - sourceRect.maxY
            if spaceAbove >= spaceBelow {
                targetY = max(0.0, preferredAboveY)
            } else {
                targetY = min(max(0.0, 1.0 - targetHeight), preferredBelowY)
            }
        }

        return NormalizedRect(
            x: min(max(targetX, 0.0), max(0.0, 1.0 - targetWidth)),
            y: min(max(targetY, 0.0), max(0.0, 1.0 - targetHeight)),
            width: targetWidth,
            height: targetHeight
        )
    }

    private func normalizedDraftRect(
        from start: CGPoint,
        to end: CGPoint,
        in canvasSize: CGSize
    ) -> NormalizedRect {
        let x1 = min(max(Double(start.x / canvasSize.width), 0.0), 1.0)
        let y1 = min(max(Double(start.y / canvasSize.height), 0.0), 1.0)
        let x2 = min(max(Double(end.x / canvasSize.width), 0.0), 1.0)
        let y2 = min(max(Double(end.y / canvasSize.height), 0.0), 1.0)
        return NormalizedRect(
            x: min(x1, x2),
            y: min(y1, y2),
            width: abs(x2 - x1),
            height: abs(y2 - y1)
        )
    }

    private func toggleCropMode() {
        cancelCalloutPlacement()
        if isCropMode {
            isCropMode = false
            if selection == .crop {
                selection = nil
            }
        } else {
            isCropMode = true
            selection = .crop
            if editState.cropRect == nil {
                editState.cropRect = NormalizedRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)
                onCommitEdit(editState)
            }
        }
    }

    private func resetCrop() {
        cancelCalloutPlacement()
        isCropMode = false
        if selection == .crop {
            selection = nil
        }
        guard editState.cropRect != nil else { return }
        editState.cropRect = nil
        onCommitEdit(editState)
    }

    private func addRectangleAnnotation() {
        cancelCalloutPlacement()
        let offset = Double(editState.shapes.count % 4) * 0.03
        let start = NormalizedPoint(x: 0.35 + offset, y: 0.35 + offset).clamped()
        let end = NormalizedPoint(x: 0.65 + offset, y: 0.60 + offset).clamped()

        let shape = ShapeAnnotation(
            kind: .rectangle,
            startPoint: start,
            endPoint: end,
            color: .red,
            lineWidth: 3.0
        )

        isCropMode = false
        editState.shapes.append(shape)
        selection = .shape(shape.id)
        onCommitEdit(editState)
    }

    private func addArrowAnnotation() {
        cancelCalloutPlacement()
        let offset = Double(editState.shapes.count % 4) * 0.03
        let start = NormalizedPoint(x: 0.32 + offset, y: 0.30 + offset).clamped()
        let end = NormalizedPoint(x: 0.56 + offset, y: 0.52 + offset).clamped()

        let shape = ShapeAnnotation(
            kind: .arrow,
            startPoint: start,
            endPoint: end,
            color: .red,
            lineWidth: 3.5
        )

        isCropMode = false
        editState.shapes.append(shape)
        selection = .shape(shape.id)
        onCommitEdit(editState)
    }

    private func addMosaicAnnotation() {
        cancelCalloutPlacement()
        let offset = Double(editState.mosaics.count % 4) * 0.03
        let rect = NormalizedRect(
            x: 0.40 + offset,
            y: 0.42 + offset,
            width: 0.20,
            height: 0.12
        ).clamped(minSize: 0.04)

        let mosaic = MosaicRect(rect: rect, blockScale: 16.0)

        isCropMode = false
        editState.mosaics.append(mosaic)
        selection = .mosaic(mosaic.id)
        onCommitEdit(editState)
    }

    private func toggleTimestampWatermark() {
        editState.showTimestampWatermark.toggle()
        onCommitEdit(editState)
    }

    private func deleteSelectedAnnotation() {
        switch selection {
        case .callout(let id):
            editState.callouts.removeAll { $0.id == id }
        case .shape(let id):
            editState.shapes.removeAll { $0.id == id }
        case .mosaic(let id):
            editState.mosaics.removeAll { $0.id == id }
        case .crop, .none:
            return
        }
        selection = nil
        onCommitEdit(editState)
    }

    // MARK: - Helpers

    private func validateSelection(against state: ImageEditState) {
        switch selection {
        case .callout(let id):
            if !state.callouts.contains(where: { $0.id == id }) {
                selection = nil
            }
        case .shape(let id):
            if !state.shapes.contains(where: { $0.id == id }) {
                selection = nil
            }
        case .mosaic(let id):
            if !state.mosaics.contains(where: { $0.id == id }) {
                selection = nil
            }
        case .crop:
            if state.cropRect == nil {
                selection = nil
                isCropMode = false
            }
        case .none:
            break
        }
    }

    private func cornerPosition(for corner: ResizeCorner, in rect: CGRect) -> CGPoint {
        switch corner {
        case .topLeft:
            return CGPoint(x: rect.minX, y: rect.minY)
        case .topRight:
            return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottomLeft:
            return CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomRight:
            return CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }

    private func normalizedRect(from p1: NormalizedPoint, to p2: NormalizedPoint) -> NormalizedRect {
        NormalizedRect(
            x: min(p1.x, p2.x),
            y: min(p1.y, p2.y),
            width: abs(p2.x - p1.x),
            height: abs(p2.y - p1.y)
        )
    }

    private func resolvedImageSize(for image: NSImage) -> CGSize {
        if let frame, frame.pixelWidth > 0, frame.pixelHeight > 0 {
            return CGSize(width: frame.pixelWidth, height: frame.pixelHeight)
        }
        if image.size.width > 0, image.size.height > 0 {
            return image.size
        }
        return CGSize(width: 1920, height: 1080)
    }

    private func extractCGImage(from image: NSImage) -> CGImage? {
        var proposedRect = NSRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil)
    }

    private var effectiveDefaultDate: Date {
        defaultTimestampDate ?? frame?.capturedDate ?? Date()
    }

    private var effectiveWatermarkDate: Date {
        editState.customWatermarkDate ?? effectiveDefaultDate
    }

    private var resolvedTimestampText: String? {
        if let custom = editState.customWatermarkText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        if editState.customWatermarkDate != nil || defaultTimestampDate != nil || frame?.capturedDate != nil {
            return editState.resolvedWatermarkText(defaultDate: effectiveDefaultDate)
        }
        if let text = timestampPreviewText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            return text
        }
        if let seconds = frame?.timestampSeconds {
            let totalSeconds = max(0, Int(seconds.rounded()))
            let minutes = totalSeconds / 60
            let secs = totalSeconds % 60
            return String(format: "%02d:%02d", minutes, secs)
        }
        return nil
    }

    // MARK: - Keyboard Shortcuts

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        guard sourceImage != nil else { return event }

        let disallowedModifiers: NSEvent.ModifierFlags = [.command, .option, .control]
        if !event.modifierFlags.intersection(disallowedModifiers).isEmpty {
            return event
        }

        // Backspace (51) or Forward Delete (117)
        if event.keyCode == 51 || event.keyCode == 117 {
            switch selection {
            case .callout, .shape, .mosaic:
                deleteSelectedAnnotation()
                return nil
            case .crop:
                resetCrop()
                return nil
            case .none:
                return event
            }
        }

        // Escape (53)
        if event.keyCode == 53 {
            if isPlacingCallout {
                cancelCalloutPlacement()
                return nil
            }
            if isCropMode {
                isCropMode = false
                if selection == .crop {
                    selection = nil
                }
                return nil
            }
            if selection != nil {
                selection = nil
                return nil
            }
            return event
        }

        guard let key = event.charactersIgnoringModifiers?.lowercased() else {
            return event
        }

        switch key {
        case "b":
            toggleCalloutPlacementMode()
            return nil
        case "k":
            toggleCropMode()
            return nil
        case "r":
            addRectangleAnnotation()
            return nil
        case "a":
            addArrowAnnotation()
            return nil
        case "m":
            addMosaicAnnotation()
            return nil
        case "t":
            toggleTimestampWatermark()
            return nil
        default:
            return event
        }
    }
}

// MARK: - Local KeyDown Monitor (Guarded against NSTextView / WKWebView)

@MainActor
private struct AnnotationKeyDownMonitor: NSViewRepresentable {
    let isEnabled: Bool
    let onKeyDown: @MainActor (NSEvent) -> NSEvent?

    func makeCoordinator() -> Coordinator {
        Coordinator(isEnabled: isEnabled, onKeyDown: onKeyDown)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.hostView = view
        context.coordinator.syncMonitorState()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.hostView = nsView
        context.coordinator.isEnabled = isEnabled
        context.coordinator.onKeyDown = onKeyDown
        context.coordinator.syncMonitorState()
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    @MainActor
    final class Coordinator {
        weak var hostView: NSView?
        var isEnabled: Bool
        var onKeyDown: @MainActor (NSEvent) -> NSEvent?
        private var monitor: Any?

        init(isEnabled: Bool, onKeyDown: @escaping @MainActor (NSEvent) -> NSEvent?) {
            self.isEnabled = isEnabled
            self.onKeyDown = onKeyDown
        }

        func syncMonitorState() {
            if isEnabled {
                installIfNeeded()
            } else {
                uninstall()
            }
        }

        private func installIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.isEnabled else { return event }
                guard let hostWindow = self.hostView?.window,
                      hostWindow.isKeyWindow,
                      event.window === hostWindow else {
                    return event
                }
                let responder = NSApp.keyWindow?.firstResponder
                if responder is NSTextView || responder is NSTextField || responder is NSDatePicker {
                    return event
                }
                if let view = responder as? NSView {
                    var current: NSView? = view
                    while let candidate = current {
                        if candidate is NSDatePicker || candidate is NSTextView
                            || String(describing: type(of: candidate)).contains("WK") {
                            return event
                        }
                        current = candidate.superview
                    }
                }
                return self.onKeyDown(event)
            }
        }

        func uninstall() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }
}
