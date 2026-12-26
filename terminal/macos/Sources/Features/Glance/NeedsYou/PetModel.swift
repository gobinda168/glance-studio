import GlanceCore
import GlanceKit
import SwiftUI

/// What the pet shows; `PetOrb` sets it.
@MainActor
final class PetModel: ObservableObject {
    @Published var mood = PetMood.idle { didSet { if mood != oldValue { changed = Date() } } }
    @Published var size = PetPlace.defaultSize
    /// Sessions that wait for the user.
    @Published var count = 0
    /// Towards the pointer while it is over the pet, −1…1 each way (y down).
    @Published var look = CGVector.zero
    @Published var moving = false
    @Published var hovering = false
    @Published var held = false
    /// When the face last changed: its movements start from there.
    private(set) var changed = Date()

    /// The trick under way.
    @Published var act: PetAct?
    /// What the dragon does by itself just now. It keeps the face it has.
    @Published var habit: PetHabitAct?
    /// In the user's hand, or thrown.
    @Published var stance: PetStance?
    @Published var feeling: PetMood?
    /// What talking with it shows; nil while nobody does.
    @Published var talk: PetMood?
    @Published var isAnswering = false
    @Published var isChatting = false
    /// The assistant is there to talk to: it has its microphone.
    @Published var canTalk = false

    /// It is the dragon, or on its way there.
    @Published var geared = false
    /// The transformation under way, to the dragon or back.
    @Published var change: PetChange?
    /// Which way the dragon faces: 1 left, -1 right.
    @Published var facing = 1.0
    /// Where the dragon looks. Not published: its next frame reads it, and the pointer moves far more often than that.
    var gaze = CGVector.zero
    /// Where the dragon's mouth is on the pet's own square, for the flame that comes out of it. Not published, as above.
    var mouth = CGPoint(x: 14, y: 19)

    /// What it does and says shows over the orb's mode: it talks with moving lips while a session waits.
    func face(at p: Double?) -> PetMood {
        if let act, let p { return act.trick.face(at: p) }
        return feeling ?? talk ?? mood
    }

    func gear(at date: Date) -> PetGear { change.map { PetGear(at: PetGear.progress($0.part(at: date), up: $0.up), up: $0.up) } ?? PetGear(at: geared ? 1 : 0) }

    /// Its face, stance and mouth now, for the ball and the dragon alike.
    func moment(at date: Date, reduceMotion: Bool) -> PetMoment {
        let moves = moving && !reduceMotion
        if let change {
            return PetMoment(face: PetGear.face(at: change.part(at: date), up: change.up), stance: gear(at: date).stance)
        }
        let time = act.map { max(0, date.timeIntervalSince($0.from)) }
        let p = act.map { reduceMotion ? 0.9 : min(time! / $0.trick.seconds, 1) }
        let face = face(at: p)
        // Its own answer rests its mouth until the voice is there; a trick has a mouth of its own.
        let lips: CGSize? = act != nil ? nil : isAnswering ? PetVoice.mouth ?? MouthShape.rest.size : face == .speaking ? PetVoice.mouth : nil
        var now = PetMoment(face: face, stance: stance ?? PetStance(), lips: lips, time: time ?? 0)
        if let act, let p, !reduceMotion {
            now.stance = act.trick.stance(at: p)
        } else if let habit, !reduceMotion, stance == nil {
            now.stance = habit.habit.stance(at: habit.part(at: date))
        } else if let lips, moves, stance == nil {
            // The whole of it talks: a small lift and nod with the louder sounds.
            let open = lips.height
            now.stance = PetStance(y: open * 0.45, tilt: 1.6 * sin(3.1 * date.timeIntervalSince(changed)),
                                   scale: CGSize(width: 1, height: 1 + open * 0.005), ears: CGSize(width: -open * 0.8, height: open * 0.8))
        }
        return now
    }
}

struct PetMoment {
    let face: PetMood
    var stance: PetStance
    var lips: CGSize?
    /// Into the trick.
    var time = 0.0
}

struct PetChange: Equatable {
    let up: Bool
    let from: Date
    /// Turned round halfway, it starts in the middle (`PetGear.start`).
    let start: Double
    var seconds: Double { (1 - start) * PetGear.seconds(up: up) }
    func part(at date: Date) -> Double { min(start + max(date.timeIntervalSince(from), 0) / PetGear.seconds(up: up), 1) }
}

struct PetHabitAct: Equatable {
    let habit: PetHabit
    let from: Date
    func part(at date: Date) -> Double { min(max(0, date.timeIntervalSince(from)) / habit.seconds, 1) }
}

struct PetAct: Equatable {
    let trick: PetTrick
    let from: Date
}
