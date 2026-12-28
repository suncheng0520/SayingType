import Foundation
import ObjectiveC

/// What is asked of a method found by name, before it is called.
///
/// A trip (`Trip`) reads two things Apple has not published and makes one call that it
/// has not. **Each is looked up by name and held to what it is expected to take and to
/// give before it is used**, so that a release of iOS that renames or changes one
/// leaves a trip that stays in front, and never a program that stops. The app has the
/// record and the call (`HostApp`); the keyboard has one number
/// (`KeyboardViewController`), and this is all of it that the keyboard holds.
enum Runtime {

    /// Whether a method gives back what is expected and takes as many arguments,
    /// beyond the two every method has.
    ///
    /// - Parameter kind: the runtime's letter for what comes back: `@` an object, `i`
    ///   a whole number of 32 bits, `B` a yes or no.
    static func gives(_ method: Method, _ kind: String, arguments: Int) -> Bool {
        let returns = method_copyReturnType(method)
        defer { free(returns) }
        return String(cString: returns) == kind
            && Int(method_getNumberOfArguments(method)) == arguments + 2
    }

    /// A process number read from an object, or nil when the object has no such
    /// method, the method gives something else, or the number is no process.
    static func number(of object: AnyObject, _ selector: Selector) -> Int32? {
        guard let method = class_getInstanceMethod(type(of: object), selector),
            gives(method, "i", arguments: 0)
        else { return nil }
        typealias Read = @convention(c) (AnyObject, Selector) -> Int32
        let read = unsafeBitCast(method_getImplementation(method), to: Read.self)
        let number = read(object, selector)
        return number > 0 ? number : nil
    }
}
