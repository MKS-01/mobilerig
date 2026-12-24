/// A command as the phone's input service takes it, one step after another.
public enum Step: Equatable {
    case finger(Command.Phase, x: Double, y: Double)
    /// A button by its place in the USB HID Usage Tables.
    case button(page: Int, usage: Int, isDown: Bool)
    case pause(milliseconds: Int)
    /// What was sent so far is taken before anything after it.
    case settle
}

extension Command {
    private static let keyboard = 0x07, consumer = 0x0C
    private static let leftShift = 0xE1, menu = 0x40

    public var steps: [Step] {
        switch self {
        case .touch(let phase, let x, let y): [.finger(phase, x: x, y: y)] + (phase == .up ? [.settle] : [])
        case .key(let usage, let shift):
            Self.held(shift ? [Self.leftShift, usage] : [usage], on: Self.keyboard)
        // The consumer page's Menu is an iPhone's Home; twice is the app switcher.
        case .home: Self.held([Self.menu], on: Self.consumer, for: 50)
        case .switcher: Command.home.steps + [.pause(milliseconds: 100)] + Command.home.steps
        }
    }

    /// Pressed in order, let go in the opposite one.
    private static func held(_ usages: [Int], on page: Int, for milliseconds: Int = 0) -> [Step] {
        usages.map { .button(page: page, usage: $0, isDown: true) }
            + (milliseconds > 0 ? [.pause(milliseconds: milliseconds)] : [])
            + usages.reversed().map { .button(page: page, usage: $0, isDown: false) }
            + [.settle]
    }
}
