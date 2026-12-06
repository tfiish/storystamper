/// Ready-made colors offered as one-click swatches beside the color pickers.
enum ColorPreset {
    static let background: [ColorSwatch] = [
        ColorSwatch(name: "Black", color: .black),
        ColorSwatch(name: "Dark Gray", color: .darkGray),
        ColorSwatch(name: "Light Gray", color: .lightGray),
        ColorSwatch(name: "White", color: .white),
    ]
    static let text: [ColorSwatch] = [
        ColorSwatch(name: "White", color: .white),
        ColorSwatch(name: "Black", color: .black),
    ]
}
