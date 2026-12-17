import XCTest
@testable import ShenSwift

final class ReaderTests: XCTestCase {
    private func read(_ s: String) -> [KLValue] {
        let interp = Interp()
        var r = Reader(s, intern: { interp.internValue($0) })
        return (try? r.readAll()) ?? []
    }

    func testNumbers() {
        if case .int(let n) = read("42")[0] { XCTAssertEqual(n, 42) } else { XCTFail() }
        if case .int(let n) = read("-7")[0] { XCTAssertEqual(n, -7) } else { XCTFail() }
        if case .double(let d) = read("3.5")[0] { XCTAssertEqual(d, 3.5) } else { XCTFail() }
    }

    func testSignsAreSymbols() {
        // Lone operators must stay symbols, never parse as numbers.
        for op in ["-", "+", ">", "<=", "/"] {
            if case .sym(let s) = read(op)[0] { XCTAssertEqual(s.name, op) }
            else { XCTFail("\(op) should be a symbol") }
        }
    }

    func testBooleans() {
        if case .bool(let b) = read("true")[0] { XCTAssertTrue(b) } else { XCTFail() }
        if case .bool(let b) = read("false")[0] { XCTAssertFalse(b) } else { XCTFail() }
    }

    func testStringWithNewline() {
        let v = read("\"a\nb\"")[0]
        if case .str(let s) = v { XCTAssertEqual(s, "a\nb") } else { XCTFail() }
    }

    func testNestedList() {
        let v = read("(a (b c) ())")[0]
        XCTAssertEqual(Printer.show(v), "(a (b c) ())")
    }
}

final class PrimitiveTests: XCTestCase {
    // Pure-primitive expressions evaluate without booting the kernel.
    private let interp = Interp()
    private func eval(_ s: String) throws -> KLValue { try interp.evalKL(s) }

    func testArithmetic() throws {
        XCTAssertEqual(Printer.show(try eval("(+ 1 2)")), "3")
        XCTAssertEqual(Printer.show(try eval("(* 6 7)")), "42")
        XCTAssertEqual(Printer.show(try eval("(- 10 3)")), "7")
        XCTAssertEqual(Printer.show(try eval("(/ 6 2)")), "3")     // exact -> int
        XCTAssertEqual(Printer.show(try eval("(/ 7 2)")), "3.5")   // inexact -> double
        XCTAssertEqual(Printer.show(try eval("(+ 1 2.5)")), "3.5")
    }

    func testComparisonsReturnBool() throws {
        XCTAssertEqual(Printer.show(try eval("(> 3 2)")), "true")
        XCTAssertEqual(Printer.show(try eval("(<= 2 2)")), "true")
        XCTAssertEqual(Printer.show(try eval("(< 3 2)")), "false")
    }

    func testListOps() throws {
        XCTAssertEqual(Printer.show(try eval("(hd (cons 1 (cons 2 ())))")), "1")
        XCTAssertEqual(Printer.show(try eval("(tl (cons 1 (cons 2 ())))")), "(2)")
        XCTAssertEqual(Printer.show(try eval("(cons? (cons 1 ()))")), "true")
        XCTAssertEqual(Printer.show(try eval("(cons? 1)")), "false")
    }

    func testEqualityNumericCoercion() throws {
        XCTAssertEqual(Printer.show(try eval("(= 2 2.0)")), "true")
        XCTAssertEqual(Printer.show(try eval("(= (cons 1 ()) (cons 1 ()))")), "true")
    }

    func testTailRecursionDoesNotOverflow() throws {
        // A self-tail-recursive KL countdown over a large range must not grow
        // the host stack thanks to the trampoline.
        _ = try eval("(defun count-down (N) (if (= N 0) done (count-down (- N 1))))")
        XCTAssertEqual(Printer.show(try eval("(count-down 500000)")), "done")
    }

    func testStrRejectsNonAtoms() throws {
        XCTAssertEqual(Printer.show(try eval("(str 42)")), "\"42\"")
        XCTAssertThrowsError(try eval("(str (cons 1 ()))"))
        XCTAssertThrowsError(try eval("(str (lambda X X))"))
    }
}

/// Boots one interpreter per bundled kernel.
private func bootEveryKernel(_ body: (String, Interp) throws -> Void) throws {
    for version in Interp.supportedKernels {
        let interp = Interp()
        interp.kernelVersion = version
        try interp.boot()
        try body(version, interp)
    }
}

final class BootTests: XCTestCase {
    func testKernelBootsAndRunsShenLevelCode() throws {
        try bootEveryKernel { version, interp in
            // A kernel global established by initialise-environment.
            XCTAssertEqual(Printer.show(try interp.evalKL("(value *version*)")), "\"\(version)\"")
            // A kernel-defined function (reverse) works end to end.
            XCTAssertEqual(Printer.show(try interp.evalKL("(reverse (cons 1 (cons 2 (cons 3 ()))))")),
                           "(3 2 1)")
        }
    }

    func testKernelSelection() {
        XCTAssertTrue(Set(["43.4", "43.7"]).isSubset(of: Interp.supportedKernels))
        XCTAssertEqual(Set(Interp.supportedKernels).count, Interp.supportedKernels.count)
        XCTAssertEqual(Interp.defaultKernel, "43.7")
        let interp = Interp()
        interp.kernelVersion = "9.9"
        XCTAssertThrowsError(try interp.boot()) { error in
            let message = (error as? KLError)?.message ?? ""
            for name in ["9.9"] + Interp.supportedKernels {
                XCTAssertTrue(message.contains(name), "\(name) missing from: \(message)")
            }
        }
    }

    /// Dictionaries written through one kernel path are read through the other:
    /// `put`/`get` and `shen.dict->`/`shen.<-dict` must agree on the bucket a
    /// key lives in (43.5 changed that rule), with the native `hash` underneath.
    func testDictionaryPathsAgree() throws {
        try bootEveryKernel { version, interp in
            func shen(_ src: String) throws -> String {
                Printer.show(try interp.evalUserString(src))
            }
            let keys = ["alpha", "beta", "gamma", "delta", "epsilon", "zeta", "eta", "theta",
                        "1", "\"s\"", "[a [b 1.0]]"]
            let sliced = interp.intern("shen.dict-index").fn != nil
            XCTAssertEqual(sliced, version != "43.4", version)
            // 43.4's dictionary fails at size 1; `shen.dict-index` fixes that.
            for size in sliced ? [1, 2, 5] : [2, 5] {
                _ = try shen("(set d\(size) (shen.dict \(size)))")
                for key in keys {
                    let context = "\(version) size \(size) key \(key)"
                    _ = try shen("(put \(key) p one (value d\(size)))")
                    XCTAssertEqual(try shen("(tl (hd (shen.<-dict (value d\(size)) \(key))))"),
                                   "one", context)
                    _ = try shen("(shen.dict-> (value d\(size)) \(key) [[p | two]])")
                    XCTAssertEqual(try shen("(get \(key) p (value d\(size)))"), "two", context)
                }
                XCTAssertEqual(try shen("(length (shen.dict-keys (value d\(size))))"),
                               "\(keys.count)", "\(version) size \(size)")
            }
            // The same through the global property store.
            _ = try shen("(put kx p seven)")
            XCTAssertEqual(try shen("(tl (hd (shen.<-dict (value *property-vector*) kx)))"), "seven")
            _ = try shen("(shen.dict-> (value *property-vector*) ky [[p | eight]])")
            XCTAssertEqual(try shen("(get ky p)"), "eight")
        }
    }

    /// REPL EOF follows Shen/JIT: stdin reads -1 for programs; only the REPL's
    /// own read (shen-swift.repl-read) exits.
    func testReplReadIsTheOnlyEOFExit() throws {
        try bootEveryKernel { _, interp in
            XCTAssertNotNil(interp.intern("shen-swift.repl-read").fn)
            XCTAssertNotNil(interp.intern("shen-swift.exit").fn)
        }
    }

    /// ShenOSKernel 43.x behaviour the port's boot and overrides must preserve.
    func testKernel43Behaviour() throws {
        try bootEveryKernel { _, interp in
            func shen(_ src: String) throws -> String {
                Printer.show(try interp.evalUserString(src))
            }
            // 42.0: redefining a function with arity 0 invalidates its lambda form,
            // so `fn` sees the new definition (and calls the zero-place function).
            _ = try shen("(define f42 X -> X)")
            _ = try shen("(define f42 -> 5)")
            XCTAssertEqual(try shen("(fn f42)"), "5")
            // Property store (shen.dict) round trip, and the native hash agrees
            // with `=` (1 / 1.0 must land in the same bucket).
            XCTAssertEqual(try shen("(do (put k42 p 7) (get k42 p))"), "7")
            XCTAssertEqual(try shen("(do (put 1 p one) (get 1.0 p))"), "one")
            XCTAssertEqual(try shen("(= (hash [a \"b\" 1] 997) (hash [a \"b\" 1.0] 997))"), "true")
            // The 42.x kernel error string for (head []) (S42 added the newline).
            XCTAssertEqual(try shen("(trap-error (head []) (lambda E (error-to-string E)))"),
                           "\"head expects a non-empty list\n\"")
            // 42.1: source-form handlers ride along in macroexpand.
            XCTAssertEqual(try shen("(macroexpand [input+ number])"),
                           "(shen.input-h+ number (stinput))")
            XCTAssertEqual(try shen("(char-stream? (stinput))"), "false")
            XCTAssertEqual(try shen("(arity char-stream?)"), "1")
            XCTAssertEqual(try shen("(arity read-unit-string)"), "1")
            XCTAssertEqual(try shen("(arity write-string)"), "2")
        }
    }

    /// 42.1: `read` at EOF parses a final expression with no trailing newline
    /// (file streams report -1 at EOF).
    func testReadAtEOFWithoutNewline() throws {
        let file = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("shen-swift-eof-\(UUID().uuidString).shen")
        try "(+ 1 2)".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        try bootEveryKernel { version, interp in
            let v = try interp.evalUserString("(read (open \"\(file.path)\" in))")
            XCTAssertEqual(Printer.show(v), "(+ 1 2)", version)
        }
    }
}

/// Ordering guarantees that only show up in the built CLI, when stdout is a pipe
/// (fully buffered) rather than a tty (line buffered).
final class CLIOutputOrderingTests: XCTestCase {
    /// Directory holding the built products (and hence the `shen-swift` binary).
    private var productsDirectory: URL {
        for bundle in Bundle.allBundles where bundle.bundlePath.hasSuffix(".xctest") {
            return bundle.bundleURL.deletingLastPathComponent()
        }
        return Bundle.main.bundleURL
    }

    /// `SHEN_KERNEL` selects the kernel the CLI boots; unset means the default,
    /// and an unknown version fails with the supported list.
    func testShenKernelEnvironmentVariable() throws {
        let binary = productsDirectory.appendingPathComponent("shen-swift")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: binary.path),
                          "shen-swift executable not built")
        func run(_ kernel: String?) throws -> (Int32, String) {
            let proc = Process()
            proc.executableURL = binary
            proc.arguments = ["eval", "-e", "(version)"]
            var env = ProcessInfo.processInfo.environment
            env["SHEN_KERNEL"] = kernel
            proc.environment = env
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return (proc.terminationStatus, String(data: data, encoding: .utf8) ?? "")
        }
        for version in [nil] + Interp.supportedKernels.map(Optional.some) {
            let (status, out) = try run(version)
            XCTAssertEqual(status, 0, out)
            XCTAssertEqual(out, "\(version ?? Interp.defaultKernel)\n")
        }
        let (status, out) = try run("9.9")
        XCTAssertNotEqual(status, 0)
        XCTAssertTrue(out.contains("supported: " + Interp.supportedKernels.joined(separator: ", ")), out)
    }

    /// `(load FILE)` must print each toplevel form's value as the form is
    /// evaluated and only then the `loaded` result — launcher output and kernel
    /// output share one buffer, so neither can jump the queue.
    func testLoadEchoesFormsBeforeLoadedMessage() throws {
        let binary = productsDirectory.appendingPathComponent("shen-swift")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: binary.path),
                          "shen-swift executable not built")

        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("shen-swift-load-echo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "\"PROBE\"\n(+ 40 2)\n".write(to: dir.appendingPathComponent("probe.shen"),
                                          atomically: true, encoding: .utf8)

        let proc = Process()
        proc.executableURL = binary
        proc.arguments = ["eval", "-e", "(load \"probe.shen\")"]
        proc.currentDirectoryURL = dir
        let pipe = Pipe()                       // a pipe, not a tty: full buffering
        proc.standardOutput = pipe
        try proc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        let lines = (String(data: data, encoding: .utf8) ?? "")
            .split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        let probe = lines.firstIndex(of: "\"PROBE\"")
        let answer = lines.firstIndex(of: "42")
        let loaded = lines.firstIndex(of: "loaded")
        XCTAssertNotNil(probe, "no per-form echo of \"PROBE\" in: \(lines)")
        XCTAssertNotNil(answer, "no per-form echo of 42 in: \(lines)")
        XCTAssertNotNil(loaded, "no `loaded` message in: \(lines)")
        if let probe, let answer, let loaded {
            XCTAssertLessThan(probe, answer, "toplevel forms echoed out of order: \(lines)")
            XCTAssertLessThan(answer, loaded, "`loaded` printed before the file's own output: \(lines)")
        }
    }
}
