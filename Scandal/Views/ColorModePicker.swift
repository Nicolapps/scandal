import SwiftUI

/// Color or gray, as the system's segmented control with a swatch in each segment. On iOS it's
/// UIKit's control, which can be taller than SwiftUI's (38 points instead of 32) while keeping
/// the system's selection animation.
///
/// With Differentiate Without Color turned on, the segments say "Color" and "Gray" instead.
struct ColorModePicker: View {
    @Binding var selection: ColorMode
    /// The standard 32-point control, for list rows; otherwise 38 points tall.
    var isCompact = false
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    static let height: CGFloat = 38
    private static let swatchSize: CGFloat = 22

    private var showsNames: Bool { differentiateWithoutColor }

    var body: some View {
        #if os(iOS)
        if isCompact {
            // SwiftUI's own control: a list row treats it like any other control (its height
            // and separator), which it doesn't for UIKit's.
            Picker("Color", selection: $selection) {
                ForEach(ColorMode.allCases) { mode in
                    Group {
                        if showsNames {
                            Text(mode.title)
                        } else {
                            Image(uiImage: Self.image(mode))
                        }
                    }
                    .accessibilityLabel(mode.title)
                    .tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: showsNames ? 130 : 100)
        } else {
            Segments(selection: $selection, showsNames: showsNames)
                .id(showsNames)
                .frame(width: showsNames ? 130 : 100, height: Self.height)
        }
        #else
        Picker("Color", selection: $selection) {
            ForEach(ColorMode.allCases) { mode in
                Group {
                    if showsNames {
                        Text(mode.title)
                    } else {
                        Image(nsImage: Self.image(mode))
                            .accessibilityLabel(mode.title)
                    }
                }
                .tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        #endif
    }

    #if os(iOS)
    private struct Segments: UIViewRepresentable {
        @Binding var selection: ColorMode
        let showsNames: Bool

        func makeUIView(context: Context) -> UISegmentedControl {
            let items: [Any] = ColorMode.allCases.map { mode in
                showsNames ? mode.title as Any : ColorModePicker.image(mode) as Any
            }
            let control = UISegmentedControl(items: items)
            control.addAction(UIAction { action in
                guard let control = action.sender as? UISegmentedControl else { return }
                selection = ColorMode.allCases[control.selectedSegmentIndex]
            }, for: .valueChanged)
            return control
        }

        func updateUIView(_ control: UISegmentedControl, context: Context) {
            control.selectedSegmentIndex = ColorMode.allCases.firstIndex(of: selection) ?? 0
        }
    }

    /// The swatch drawn once into a bitmap, kept in its own colors rather than tinted.
    @MainActor
    fileprivate static func image(_ mode: ColorMode) -> UIImage {
        let renderer = ImageRenderer(content: Swatch(mode: mode).frame(width: swatchSize, height: swatchSize))
        renderer.scale = 3
        let image = renderer.uiImage ?? UIImage()
        image.accessibilityLabel = mode.title
        return image.withRenderingMode(.alwaysOriginal)
    }
    #else
    @MainActor
    fileprivate static func image(_ mode: ColorMode) -> NSImage {
        let renderer = ImageRenderer(content: Swatch(mode: mode).frame(width: 16, height: 16))
        renderer.scale = 2
        return renderer.nsImage ?? NSImage()
    }
    #endif
}

extension ColorMode {
    var title: String { self == .color ? "Color" : "Gray" }
}

/// One round swatch: a rainbow wheel for color, a soft gray gradient for gray, each sitting
/// slightly into the control under a light inner shadow.
struct Swatch: View {
    let mode: ColorMode

    private static let rainbow: [Color] = [.red, .orange, .yellow, .green, .blue, .purple, .red]

    private var paint: AnyShapeStyle {
        if mode == .color {
            AnyShapeStyle(AngularGradient(colors: Self.rainbow, center: .center))
        } else {
            AnyShapeStyle(LinearGradient(colors: [Color(white: 0.82), Color(white: 0.42)], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }

    var body: some View {
        Circle()
            .fill(paint.shadow(.inner(color: .black.opacity(0.25), radius: 2)))
    }
}
