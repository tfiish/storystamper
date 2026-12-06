/// One entry in a row of one-click color presets.
struct ColorSwatch: Identifiable, Hashable, Sendable {
    let name: String
    let color: RGBAColor

    var id: String { name }
}
