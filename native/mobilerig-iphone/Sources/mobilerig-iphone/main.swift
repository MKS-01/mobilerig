// One real iPhone's screen on stdout, its input from stdin, until stdin closes. CoreDevice (private)
// is called only here. Messages never name a phone, user or address.
import CoreDevice
import Foundation
import PhoneWire

func note(_ text: String) {
    FileHandle.standardError.write(Data("mobilerig-iphone: \(text)\n".utf8))
}

/// About the picture still up, so never taken for why it ended.
func warn(_ text: String) {
    FileHandle.standardError.write(Data("mobilerig-iphone notice: \(text)\n".utf8))
}

func die(_ text: String) -> Never {
    note(text)
    exit(1)
}

signal(SIGPIPE, SIG_IGN)
guard CommandLine.arguments.count == 2, let identifier = UUID(uuidString: CommandLine.arguments[1]) else {
    die("usage: mobilerig-iphone <CoreDevice identifier>")
}

Task {
    do {
        try await Phone(identifier).run()
    } catch let failure as Phone.Failure {
        die(failure.what)
    } catch {
        // The number only: CoreDevice's own words can name the phone.
        switch (error as NSError).code {
        case 9021: die("This iPhone needs iOS 27 or later.")
        case 9022: die("Its screen is in use. Close its window in Device Hub.")
        case let code: die("CoreDevice gave error \(code). Unlock the iPhone and check Developer Mode.")
        }
    }
}
dispatchMain()
