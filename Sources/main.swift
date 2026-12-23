import Foundation

// `Jarvis --plan "open Safari"` shows what a command would do, without doing it.
// `Jarvis --do "what's the weather"` does it and prints the reply.
let args = CommandLine.arguments
if args.count == 2, args[1] == "--install" {   // Used by build.sh.
    do { try AlwaysOn.set(true); exit(0) } catch { print(error); exit(1) }
} else if args.count == 3, args[1] == "--connect" {   // Prints the key to add to that repository.
    Task { @MainActor in
        guard let key = await GitHub.connect(args[2]) else { print("That didn't work. Use: --connect owner/repository"); exit(1) }
        print(key); exit(0)
    }
    RunLoop.main.run()
} else if args.count > 2, args[1] == "--plan" || args[1] == "--do" {
    Task { @MainActor in
        let jarvis = Assistant()
        for text in args.dropFirst(2) {
            if args[1] == "--plan" {
                do {
                    var out: [String] = []
                    for part in Brain.split(text) { let s = try await Brain().plan(part); out.append("\(s.action.rawValue) [\(s.target)] [\(s.text)]") }
                    print("\(text)\n   -> " + out.joined(separator: "  +  "))
                } catch { print("\(text)\n   -> ERROR \(error)") }
            } else { print("\(text)\n   -> \(await jarvis.handle(text).0)") }
        }
        exit(0)
    }
    RunLoop.main.run()
} else {
    JarvisApp.main()
}
