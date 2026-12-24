//
//  TestProgram.swift
//  Yomu
//
//  A small DEX built inside the app to exercise the interpreter without an
//  extension's libraries. The program is real Dalvik bytecode: arithmetic,
//  a loop, a call between methods, strings, fields, an object and an array.
//

import Foundation

enum InterpreterSelfTest {
    struct Check: Identifiable, Sendable {
        var id: String { name }

        let name: String
        let expected: String
        let actual: String
        let instructions: Int

        var passed: Bool { expected == actual }
    }

    /// The test program's DEX, built the same way the self-test builds it.
    static func makeDEX() -> Data {
        TestProgram.make()
    }

    static func run() -> [Check] {
        let data = TestProgram.make()
        let checks: [Check]

        do {
            let dex = try DexFile(data: data)
            let vm = VirtualMachine(dex: dex)
            checks = Self.checks(with: vm)
        } catch {
            return [
                Check(
                    name: "Build the test program",
                    expected: "ready",
                    actual: error.localizedDescription,
                    instructions: 0
                )
            ]
        }

        return checks
    }

    private static func checks(with vm: VirtualMachine) -> [Check] {
        var results: [Check] = []

        func check(
            _ name: String,
            _ expected: String,
            _ body: () throws -> VirtualMachine.Outcome
        ) {
            do {
                let outcome = try body()
                results.append(
                    Check(
                        name: name,
                        expected: expected,
                        actual: outcome.text,
                        instructions: outcome.instructions
                    )
                )
            } catch {
                results.append(
                    Check(
                        name: name,
                        expected: expected,
                        actual: error.localizedDescription,
                        instructions: 0
                    )
                )
            }
        }

        check("add(2, 3)", "5") {
            try vm.run(
                className: "test.Sample",
                methodName: "add",
                descriptor: "(II)I",
                arguments: [.int(2), .int(3)]
            )
        }

        check("double(21)", "42") {
            try vm.run(
                className: "test.Sample",
                methodName: "double",
                descriptor: "(I)I",
                arguments: [.int(21)]
            )
        }

        check("sum(10)", "45") {
            try vm.run(
                className: "test.Sample",
                methodName: "sum",
                descriptor: "(I)I",
                arguments: [.int(10)]
            )
        }

        check("hello()", "\"hello from dalvik\"") {
            try vm.run(
                className: "test.Sample",
                methodName: "hello",
                descriptor: "()Ljava/lang/String;"
            )
        }

        check("lengthOf(\"dalvik\")", "6") {
            try vm.run(
                className: "test.Sample",
                methodName: "lengthOf",
                descriptor: "(Ljava/lang/String;)I",
                arguments: [vm.makeString("dalvik")]
            )
        }

        check("isEqual(7, 7)", "1") {
            try vm.run(
                className: "test.Sample",
                methodName: "isEqual",
                descriptor: "(II)I",
                arguments: [.int(7), .int(7)]
            )
        }

        check("isEqual(7, 8)", "0") {
            try vm.run(
                className: "test.Sample",
                methodName: "isEqual",
                descriptor: "(II)I",
                arguments: [.int(7), .int(8)]
            )
        }

        check("unbox(42)", "42") {
            try vm.run(
                className: "test.Sample",
                methodName: "unbox",
                descriptor: "(I)I",
                arguments: [.int(42)]
            )
        }

        check("nextCounter()", "1") {
            try vm.run(
                className: "test.Sample",
                methodName: "nextCounter",
                descriptor: "()I"
            )
        }

        check("nextCounter() again", "2") {
            try vm.run(
                className: "test.Sample",
                methodName: "nextCounter",
                descriptor: "()I"
            )
        }

        check("arrayCheck()", "23") {
            try vm.run(
                className: "test.Sample",
                methodName: "arrayCheck",
                descriptor: "()I"
            )
        }

        check("divideCaught()", "7") {
            try vm.run(
                className: "test.Sample",
                methodName: "divideCaught",
                descriptor: "()I"
            )
        }

        check("throwCaught()", "9") {
            try vm.run(
                className: "test.Sample",
                methodName: "throwCaught",
                descriptor: "()I"
            )
        }

        check("rxChain()", "\"abc!\"") {
            try vm.run(
                className: "test.Sample",
                methodName: "rxChain",
                descriptor: "()Ljava/lang/String;"
            )
        }

        check("kotlinChain()", "\"abc!\"") {
            try vm.run(
                className: "test.Sample",
                methodName: "kotlinChain",
                descriptor: "()Ljava/lang/String;"
            )
        }

        check("uriChain()", "\"https://example.com/manga?q=one%20two#top\"") {
            try vm.run(
                className: "test.Sample",
                methodName: "uriChain",
                descriptor: "()Ljava/lang/String;"
            )
        }

        return results
    }
}

// MARK: - The program's DEX

private enum TestProgram {
    struct TestField {
        let name: String
        let type: String
        let isStatic: Bool
    }

    struct TryBlock {
        let start: Int
        let count: Int
        let type: String?
        let address: Int
    }

    struct TestMethod {
        let name: String
        let descriptor: String
        let isStatic: Bool
        let isDirect: Bool
        let registers: Int
        let code: (Pools) -> [UInt16]
        var tries: [TryBlock] = []
    }

    struct TestClass {
        let name: String
        let superName: String
        let fields: [TestField]
        let methods: [TestMethod]
    }

    /// Where a name sits in the pools once they are sorted, for the code that
    /// has to point at a string, type, field or method.
    struct Pools {
        let stringIndex: (String) -> Int
        let typeIndex: (String) -> Int
        let fieldIndex: (String, String, String) -> Int
        let methodIndex: (String, String, String) -> Int
    }

    /// Names the program's code points at that no class in it declares.
    struct External {
        var strings: [String] = []
        var types: [String] = []
        var methods: [(owner: String, name: String, descriptor: String)] = []
        var fields: [(owner: String, name: String, type: String)] = []
    }

    static func make() -> Data {
        let classes: [TestClass] = [
            TestClass(
                name: "Ltest/Box;",
                superName: "Ljava/lang/Object;",
                fields: [
                    TestField(name: "value", type: "I", isStatic: false)
                ],
                methods: [
                    TestMethod(
                        name: "<init>",
                        descriptor: "(I)V",
                        isStatic: false,
                        isDirect: true,
                        registers: 2,
                        code: { pools in
                            var code = CodeWriter()
                            code.invoke(0x70, [0], pools.methodIndex("Ljava/lang/Object;", "<init>", "()V"))
                            code.field(0x59, 1, 0, pools.fieldIndex("Ltest/Box;", "value", "I"))
                            code.one(0x0E)
                            return code.words
                        }
                    ),
                    TestMethod(
                        name: "get",
                        descriptor: "()I",
                        isStatic: false,
                        isDirect: false,
                        registers: 1,
                        code: { pools in
                            var code = CodeWriter()
                            code.field(0x52, 0, 0, pools.fieldIndex("Ltest/Box;", "value", "I"))
                            code.reg(0x0F, 0)
                            return code.words
                        }
                    ),
                ]
            ),
            TestClass(
                name: "Ltest/Thunk;",
                superName: "Ljava/lang/Object;",
                fields: [],
                methods: [
                    TestMethod(
                        name: "<init>",
                        descriptor: "()V",
                        isStatic: false,
                        isDirect: true,
                        registers: 1,
                        code: { pools in
                            var code = CodeWriter()
                            code.invoke(0x70, [0], pools.methodIndex("Ljava/lang/Object;", "<init>", "()V"))
                            code.one(0x0E)
                            return code.words
                        }
                    ),
                    TestMethod(
                        name: "call",
                        descriptor: "()Ljava/lang/Object;",
                        isStatic: false,
                        isDirect: false,
                        registers: 1,
                        code: { pools in
                            var code = CodeWriter()
                            code.constantString(0, pools.stringIndex("abc"))
                            code.reg(0x11, 0)
                            return code.words
                        }
                    ),
                ]
            ),
            TestClass(
                name: "Ltest/Doubler;",
                superName: "Ljava/lang/Object;",
                fields: [],
                methods: [
                    TestMethod(
                        name: "<init>",
                        descriptor: "()V",
                        isStatic: false,
                        isDirect: true,
                        registers: 1,
                        code: { pools in
                            var code = CodeWriter()
                            code.invoke(0x70, [0], pools.methodIndex("Ljava/lang/Object;", "<init>", "()V"))
                            code.one(0x0E)
                            return code.words
                        }
                    ),
                    TestMethod(
                        name: "apply",
                        descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;",
                        isStatic: false,
                        isDirect: false,
                        registers: 3,
                        code: { pools in
                            var code = CodeWriter()
                            code.constantString(0, pools.stringIndex("!"))
                            code.invoke(
                                0x6E,
                                [2, 0],
                                pools.methodIndex(
                                    "Ljava/lang/String;",
                                    "concat",
                                    "(Ljava/lang/String;)Ljava/lang/String;"
                                )
                            )
                            code.reg(0x0C, 0)
                            code.reg(0x11, 0)
                            return code.words
                        }
                    ),
                ]
            ),
            TestClass(
                name: "Ltest/Collector;",
                superName: "Ljava/lang/Object;",
                fields: [],
                methods: [
                    TestMethod(
                        name: "<init>",
                        descriptor: "()V",
                        isStatic: false,
                        isDirect: true,
                        registers: 1,
                        code: { pools in
                            var code = CodeWriter()
                            code.invoke(0x70, [0], pools.methodIndex("Ljava/lang/Object;", "<init>", "()V"))
                            code.one(0x0E)
                            return code.words
                        }
                    ),
                    TestMethod(
                        name: "accept",
                        descriptor: "(Ljava/lang/Object;)V",
                        isStatic: false,
                        isDirect: false,
                        registers: 2,
                        code: { pools in
                            var code = CodeWriter()
                            code.field(0x69, 1, pools.fieldIndex("Ltest/Sample;", "rxResult", "Ljava/lang/String;"))
                            code.one(0x0E)
                            return code.words
                        }
                    ),
                ]
            ),
            TestClass(
                name: "Ltest/Sample;",
                superName: "Ljava/lang/Object;",
                fields: [
                    TestField(name: "counter", type: "I", isStatic: true),
                    TestField(name: "rxResult", type: "Ljava/lang/String;", isStatic: true),
                ],
                methods: [
                    TestMethod(
                        name: "add",
                        descriptor: "(II)I",
                        isStatic: true,
                        isDirect: true,
                        registers: 2,
                        code: { _ in
                            var code = CodeWriter()
                            code.binary(0x90, 0, 0, 1)
                            code.reg(0x0F, 0)
                            return code.words
                        }
                    ),
                    TestMethod(
                        name: "double",
                        descriptor: "(I)I",
                        isStatic: true,
                        isDirect: true,
                        registers: 1,
                        code: { pools in
                            var code = CodeWriter()
                            code.invoke(0x71, [0, 0], pools.methodIndex("Ltest/Sample;", "add", "(II)I"))
                            code.reg(0x0A, 0)
                            code.reg(0x0F, 0)
                            return code.words
                        }
                    ),
                    TestMethod(
                        name: "sum",
                        descriptor: "(I)I",
                        isStatic: true,
                        isDirect: true,
                        registers: 3,
                        code: { _ in
                            var code = CodeWriter()
                            code.nibble(0x12, 0, 0)
                            code.nibble(0x12, 1, 0)
                            code.branch(0x35, 0, 2, 7)
                            code.binary(0x90, 1, 1, 0)
                            code.literal8(0xD8, 0, 0, 1)
                            code.jump(0x28, -6)
                            code.reg(0x0F, 1)
                            return code.words
                        }
                    ),
                    TestMethod(
                        name: "hello",
                        descriptor: "()Ljava/lang/String;",
                        isStatic: true,
                        isDirect: true,
                        registers: 1,
                        code: { pools in
                            var code = CodeWriter()
                            code.constantString(0, pools.stringIndex("hello from dalvik"))
                            code.reg(0x11, 0)
                            return code.words
                        }
                    ),
                    TestMethod(
                        name: "lengthOf",
                        descriptor: "(Ljava/lang/String;)I",
                        isStatic: true,
                        isDirect: true,
                        registers: 1,
                        code: { pools in
                            var code = CodeWriter()
                            code.invoke(0x6E, [0], pools.methodIndex("Ljava/lang/String;", "length", "()I"))
                            code.reg(0x0A, 0)
                            code.reg(0x0F, 0)
                            return code.words
                        }
                    ),
                    TestMethod(
                        name: "isEqual",
                        descriptor: "(II)I",
                        isStatic: true,
                        isDirect: true,
                        registers: 2,
                        code: { _ in
                            var code = CodeWriter()
                            code.branch(0x32, 0, 1, 4)
                            code.nibble(0x12, 0, 0)
                            code.reg(0x0F, 0)
                            code.nibble(0x12, 0, 1)
                            code.reg(0x0F, 0)
                            return code.words
                        }
                    ),
                    TestMethod(
                        name: "unbox",
                        descriptor: "(I)I",
                        isStatic: true,
                        isDirect: true,
                        registers: 2,
                        code: { pools in
                            var code = CodeWriter()
                            code.type(0x22, 0, pools.typeIndex("Ltest/Box;"))
                            code.invoke(0x70, [0, 1], pools.methodIndex("Ltest/Box;", "<init>", "(I)V"))
                            code.invoke(0x6E, [0], pools.methodIndex("Ltest/Box;", "get", "()I"))
                            code.reg(0x0A, 0)
                            code.reg(0x0F, 0)
                            return code.words
                        }
                    ),
                    TestMethod(
                        name: "nextCounter",
                        descriptor: "()I",
                        isStatic: true,
                        isDirect: true,
                        registers: 1,
                        code: { pools in
                            var code = CodeWriter()
                            let counter = pools.fieldIndex("Ltest/Sample;", "counter", "I")
                            code.field(0x60, 0, counter)
                            code.literal8(0xD8, 0, 0, 1)
                            code.field(0x67, 0, counter)
                            code.reg(0x0F, 0)
                            return code.words
                        }
                    ),
                    TestMethod(
                        name: "arrayCheck",
                        descriptor: "()I",
                        isStatic: true,
                        isDirect: true,
                        registers: 3,
                        code: { pools in
                            var code = CodeWriter()
                            code.nibble(0x12, 1, 3)
                            code.array(0x23, 0, 1, pools.typeIndex("[I"))
                            code.nibble(0x12, 1, 2)
                            code.short(0x13, 2, 20)
                            code.binary(0x4B, 2, 0, 1)
                            code.binary(0x44, 2, 0, 1)
                            code.pair(0x21, 1, 0)
                            code.binary(0x90, 2, 2, 1)
                            code.reg(0x0F, 2)
                            return code.words
                        }
                    ),
                    TestMethod(
                        name: "divideCaught",
                        descriptor: "()I",
                        isStatic: true,
                        isDirect: true,
                        registers: 3,
                        code: { _ in
                            var code = CodeWriter()
                            code.nibble(0x12, 0, 10)
                            code.nibble(0x12, 1, 0)
                            code.pair(0xB3, 0, 1)
                            code.nibble(0x12, 0, 1)
                            code.reg(0x0F, 0)
                            code.reg(0x0D, 2)
                            code.nibble(0x12, 0, 7)
                            code.reg(0x0F, 0)
                            return code.words
                        },
                        tries: [
                            TryBlock(
                                start: 0,
                                count: 3,
                                type: "Ljava/lang/ArithmeticException;",
                                address: 5
                            ),
                        ]
                    ),
                    TestMethod(
                        name: "throwCaught",
                        descriptor: "()I",
                        isStatic: true,
                        isDirect: true,
                        registers: 4,
                        code: { pools in
                            var code = CodeWriter()
                            code.type(0x22, 0, pools.typeIndex("Ljava/io/IOException;"))
                            code.constantString(1, pools.stringIndex("boom"))
                            code.invoke(
                                0x70,
                                [0, 1],
                                pools.methodIndex(
                                    "Ljava/io/IOException;",
                                    "<init>",
                                    "(Ljava/lang/String;)V"
                                )
                            )
                            code.reg(0x27, 0)
                            code.nibble(0x12, 0, 1)
                            code.reg(0x0F, 0)
                            code.reg(0x0D, 2)
                            code.short(0x13, 0, 9)
                            code.reg(0x0F, 0)
                            return code.words
                        },
                        tries: [
                            TryBlock(
                                start: 0,
                                count: 8,
                                type: "Ljava/io/IOException;",
                                address: 10
                            ),
                        ]
                    ),
                    TestMethod(
                        name: "rxChain",
                        descriptor: "()Ljava/lang/String;",
                        isStatic: true,
                        isDirect: true,
                        registers: 3,
                        code: { pools in
                            var code = CodeWriter()
                            let objectInit = pools.methodIndex("Ljava/lang/Object;", "<init>", "()V")
                            code.type(0x22, 0, pools.typeIndex("Ltest/Thunk;"))
                            code.invoke(0x70, [0], objectInit)
                            code.invoke(
                                0x71,
                                [0],
                                pools.methodIndex(
                                    "Lio/reactivex/Observable;",
                                    "fromCallable",
                                    "(Ljava/util/concurrent/Callable;)Lio/reactivex/Observable;"
                                )
                            )
                            code.reg(0x0C, 0)
                            code.type(0x22, 1, pools.typeIndex("Ltest/Doubler;"))
                            code.invoke(0x70, [1], objectInit)
                            code.invoke(
                                0x6E,
                                [0, 1],
                                pools.methodIndex(
                                    "Lio/reactivex/Observable;",
                                    "map",
                                    "(Lio/reactivex/functions/Function;)Lio/reactivex/Observable;"
                                )
                            )
                            code.reg(0x0C, 0)
                            code.type(0x22, 1, pools.typeIndex("Ltest/Collector;"))
                            code.invoke(0x70, [1], objectInit)
                            code.invoke(
                                0x6E,
                                [0, 1],
                                pools.methodIndex(
                                    "Lio/reactivex/Observable;",
                                    "subscribe",
                                    "(Lio/reactivex/functions/Consumer;)Lio/reactivex/disposables/Disposable;"
                                )
                            )
                            code.reg(0x0C, 2)
                            code.field(0x62, 0, pools.fieldIndex("Ltest/Sample;", "rxResult", "Ljava/lang/String;"))
                            code.reg(0x11, 0)
                            return code.words
                        }
                    ),
                    TestMethod(
                        name: "kotlinChain",
                        descriptor: "()Ljava/lang/String;",
                        isStatic: true,
                        isDirect: true,
                        registers: 2,
                        code: { pools in
                            var code = CodeWriter()
                            let objectInit = pools.methodIndex("Ljava/lang/Object;", "<init>", "()V")
                            code.type(0x22, 1, pools.typeIndex("Ltest/Doubler;"))
                            code.invoke(0x70, [1], objectInit)
                            code.constantString(0, pools.stringIndex("abc"))
                            code.invoke(
                                0x71,
                                [0],
                                pools.methodIndex(
                                    "Lkotlin/collections/CollectionsKt;",
                                    "listOf",
                                    "(Ljava/lang/Object;)Ljava/util/List;"
                                )
                            )
                            code.reg(0x0C, 0)
                            code.invoke(
                                0x71,
                                [0, 1],
                                pools.methodIndex(
                                    "Lkotlin/collections/CollectionsKt;",
                                    "map",
                                    "(Ljava/lang/Iterable;Lkotlin/jvm/functions/Function1;)Ljava/util/List;"
                                )
                            )
                            code.reg(0x0C, 0)
                            code.nibble(0x12, 1, 0)
                            code.invoke(
                                0x72,
                                [0, 1],
                                pools.methodIndex(
                                    "Ljava/util/List;",
                                    "get",
                                    "(I)Ljava/lang/Object;"
                                )
                            )
                            code.reg(0x0C, 0)
                            code.reg(0x11, 0)
                            return code.words
                        }
                    ),
                    TestMethod(
                        name: "uriChain",
                        descriptor: "()Ljava/lang/String;",
                        isStatic: true,
                        isDirect: true,
                        registers: 3,
                        code: { pools in
                            var code = CodeWriter()
                            let builder = "Landroid/net/Uri$Builder;"
                            code.constantString(0, pools.stringIndex("https://example.com"))
                            code.invoke(
                                0x71,
                                [0],
                                pools.methodIndex(
                                    "Landroid/net/Uri;",
                                    "parse",
                                    "(Ljava/lang/String;)Landroid/net/Uri;"
                                )
                            )
                            code.reg(0x0C, 0)
                            code.invoke(
                                0x6E,
                                [0],
                                pools.methodIndex(
                                    "Landroid/net/Uri;",
                                    "buildUpon",
                                    "()Landroid/net/Uri$Builder;"
                                )
                            )
                            code.reg(0x0C, 0)
                            code.constantString(1, pools.stringIndex("manga"))
                            code.invoke(
                                0x6E,
                                [0, 1],
                                pools.methodIndex(
                                    builder,
                                    "appendPath",
                                    "(Ljava/lang/String;)Landroid/net/Uri$Builder;"
                                )
                            )
                            code.reg(0x0C, 0)
                            code.constantString(1, pools.stringIndex("q"))
                            code.constantString(2, pools.stringIndex("one two"))
                            code.invoke(
                                0x6E,
                                [0, 1, 2],
                                pools.methodIndex(
                                    builder,
                                    "appendQueryParameter",
                                    "(Ljava/lang/String;Ljava/lang/String;)Landroid/net/Uri$Builder;"
                                )
                            )
                            code.reg(0x0C, 0)
                            code.constantString(1, pools.stringIndex("top"))
                            code.invoke(
                                0x6E,
                                [0, 1],
                                pools.methodIndex(
                                    builder,
                                    "fragment",
                                    "(Ljava/lang/String;)Landroid/net/Uri$Builder;"
                                )
                            )
                            code.reg(0x0C, 0)
                            code.invoke(
                                0x6E,
                                [0],
                                pools.methodIndex(
                                    builder,
                                    "build",
                                    "()Landroid/net/Uri;"
                                )
                            )
                            code.reg(0x0C, 0)
                            code.invoke(
                                0x6E,
                                [0],
                                pools.methodIndex(
                                    "Landroid/net/Uri;",
                                    "toString",
                                    "()Ljava/lang/String;"
                                )
                            )
                            code.reg(0x0C, 0)
                            code.reg(0x11, 0)
                            return code.words
                        }
                    ),
                ]
            ),
        ]

        let externals = External(
            strings: [
                "hello from dalvik", "boom", "abc", "!",
                "https://example.com", "manga", "q", "one two", "top",
            ],
            types: ["[I", "Ljava/io/IOException;", "Ljava/lang/ArithmeticException;"],
            methods: [
                ("Ljava/lang/Object;", "<init>", "()V"),
                ("Ljava/lang/String;", "length", "()I"),
                ("Ljava/lang/String;", "concat", "(Ljava/lang/String;)Ljava/lang/String;"),
                ("Ljava/io/IOException;", "<init>", "(Ljava/lang/String;)V"),
                (
                    "Lio/reactivex/Observable;",
                    "fromCallable",
                    "(Ljava/util/concurrent/Callable;)Lio/reactivex/Observable;"
                ),
                (
                    "Lio/reactivex/Observable;",
                    "map",
                    "(Lio/reactivex/functions/Function;)Lio/reactivex/Observable;"
                ),
                (
                    "Lio/reactivex/Observable;",
                    "subscribe",
                    "(Lio/reactivex/functions/Consumer;)Lio/reactivex/disposables/Disposable;"
                ),
                (
                    "Lkotlin/collections/CollectionsKt;",
                    "listOf",
                    "(Ljava/lang/Object;)Ljava/util/List;"
                ),
                (
                    "Lkotlin/collections/CollectionsKt;",
                    "map",
                    "(Ljava/lang/Iterable;Lkotlin/jvm/functions/Function1;)Ljava/util/List;"
                ),
                ("Ljava/util/List;", "get", "(I)Ljava/lang/Object;"),
                (
                    "Landroid/net/Uri;",
                    "parse",
                    "(Ljava/lang/String;)Landroid/net/Uri;"
                ),
                (
                    "Landroid/net/Uri;",
                    "buildUpon",
                    "()Landroid/net/Uri$Builder;"
                ),
                (
                    "Landroid/net/Uri;",
                    "toString",
                    "()Ljava/lang/String;"
                ),
                (
                    "Landroid/net/Uri$Builder;",
                    "appendPath",
                    "(Ljava/lang/String;)Landroid/net/Uri$Builder;"
                ),
                (
                    "Landroid/net/Uri$Builder;",
                    "appendQueryParameter",
                    "(Ljava/lang/String;Ljava/lang/String;)Landroid/net/Uri$Builder;"
                ),
                (
                    "Landroid/net/Uri$Builder;",
                    "fragment",
                    "(Ljava/lang/String;)Landroid/net/Uri$Builder;"
                ),
                (
                    "Landroid/net/Uri$Builder;",
                    "build",
                    "()Landroid/net/Uri;"
                ),
            ]
        )

        return assemble(classes, externals: externals)
    }

    // MARK: - Assembling

    private static func assemble(_ classes: [TestClass], externals: External) -> Data {
        var stringSet: Set<String> = ["Ljava/lang/Object;"]
        var typeSet: Set<String> = ["Ljava/lang/Object;"]
        var protoKeys: [(returnType: String, parameters: [String])] = []
        var fieldKeys: [(owner: String, name: String, type: String)] = []
        var methodKeys: [(owner: String, name: String, descriptor: String)] = []
        var methodSources: [String: TestMethod] = [:]

        func addType(_ descriptor: String) {
            typeSet.insert(descriptor)
            stringSet.insert(descriptor)
        }

        func addMethod(_ owner: String, _ name: String, _ descriptor: String) {
            let (parameters, returnType) = split(descriptor)
            addType(returnType)
            parameters.forEach { addType($0) }
            stringSet.insert(name)
            addType(owner)

            let proto = (returnType: returnType, parameters: parameters)
            if !protoKeys.contains(where: { $0.returnType == proto.returnType && $0.parameters == proto.parameters }) {
                protoKeys.append(proto)
            }

            let key = (owner: owner, name: name, descriptor: descriptor)
            if !methodKeys.contains(where: { $0 == key }) {
                methodKeys.append(key)
            }
        }

        func addField(_ owner: String, _ name: String, _ type: String) {
            addType(owner)
            addType(type)
            stringSet.insert(name)
            let key = (owner: owner, name: name, type: type)
            if !fieldKeys.contains(where: { $0 == key }) { fieldKeys.append(key) }
        }

        externals.strings.forEach { stringSet.insert($0) }
        externals.types.forEach { addType($0) }
        externals.methods.forEach { addMethod($0.owner, $0.name, $0.descriptor) }
        externals.fields.forEach { addField($0.owner, $0.name, $0.type) }

        for testClass in classes {
            addType(testClass.name)
            addType(testClass.superName)

            for field in testClass.fields {
                addType(field.type)
                stringSet.insert(field.name)
                let key = (owner: testClass.name, name: field.name, type: field.type)
                if !fieldKeys.contains(where: { $0 == key }) { fieldKeys.append(key) }
            }

            for method in testClass.methods {
                let (parameters, returnType) = split(method.descriptor)
                addType(returnType)
                parameters.forEach { addType($0) }
                stringSet.insert(method.name)

                let proto = (returnType: returnType, parameters: parameters)
                if !protoKeys.contains(where: { $0.returnType == proto.returnType && $0.parameters == proto.parameters }) {
                    protoKeys.append(proto)
                }

                let key = (owner: testClass.name, name: method.name, descriptor: method.descriptor)
                if !methodKeys.contains(where: { $0 == key }) {
                    methodKeys.append(key)
                    methodSources[keyText(key.owner, key.name, key.descriptor)] = method
                }
            }
        }

        for proto in protoKeys {
            stringSet.insert(shorty(proto.returnType, proto.parameters))
        }

        let strings = stringSet.sorted(by: utf16Less)
        var stringIndex: [String: Int] = [:]
        for (index, text) in strings.enumerated() { stringIndex[text] = index }

        let types = typeSet.sorted { (stringIndex[$0] ?? 0) < (stringIndex[$1] ?? 0) }
        var typeIndex: [String: Int] = [:]
        for (index, descriptor) in types.enumerated() { typeIndex[descriptor] = index }

        let protos = protoKeys.sorted { lhs, rhs in
            let leftReturn = typeIndex[lhs.returnType] ?? 0
            let rightReturn = typeIndex[rhs.returnType] ?? 0
            if leftReturn != rightReturn { return leftReturn < rightReturn }
            let leftParameters = lhs.parameters.map { typeIndex[$0] ?? 0 }
            let rightParameters = rhs.parameters.map { typeIndex[$0] ?? 0 }
            return leftParameters.lexicographicallyPrecedes(rightParameters)
        }

        func protoIndex(_ descriptor: String) -> Int {
            let (parameters, returnType) = split(descriptor)
            return protos.firstIndex {
                $0.returnType == returnType && $0.parameters == parameters
            } ?? 0
        }

        let fields = fieldKeys.sorted { lhs, rhs in
            let left = [typeIndex[lhs.owner] ?? 0, stringIndex[lhs.name] ?? 0, typeIndex[lhs.type] ?? 0]
            let right = [typeIndex[rhs.owner] ?? 0, stringIndex[rhs.name] ?? 0, typeIndex[rhs.type] ?? 0]
            return left.lexicographicallyPrecedes(right)
        }

        let methods = methodKeys.sorted { lhs, rhs in
            let left = [typeIndex[lhs.owner] ?? 0, stringIndex[lhs.name] ?? 0, protoIndex(lhs.descriptor)]
            let right = [typeIndex[rhs.owner] ?? 0, stringIndex[rhs.name] ?? 0, protoIndex(rhs.descriptor)]
            return left.lexicographicallyPrecedes(right)
        }

        let sortedClasses = classes.sorted {
            (typeIndex[$0.name] ?? 0) < (typeIndex[$1.name] ?? 0)
        }

        func fieldIndex(_ owner: String, _ name: String, _ type: String) -> Int {
            fields.firstIndex {
                $0.owner == owner && $0.name == name && $0.type == type
            } ?? 0
        }

        let pools = Pools(
            stringIndex: { stringIndex[$0] ?? 0 },
            typeIndex: { typeIndex[$0] ?? 0 },
            fieldIndex: { fieldIndex($0, $1, $2) },
            methodIndex: { owner, name, descriptor in
                methods.firstIndex {
                    $0.owner == owner && $0.name == name && $0.descriptor == descriptor
                } ?? 0
            }
        )

        // Tables first, then the data section they point into.
        var writer = ByteWriter()

        let headerSize = 0x70
        writer.reserve(headerSize)

        let stringIdsOffset = writer.count
        writer.reserve(strings.count * 4)

        let typeIdsOffset = writer.count
        for descriptor in types {
            writer.u32(UInt32(stringIndex[descriptor] ?? 0))
        }

        let protoIdsOffset = writer.count
        for proto in protos {
            writer.u32(UInt32(stringIndex[shorty(proto.returnType, proto.parameters)] ?? 0))
            writer.u32(UInt32(typeIndex[proto.returnType] ?? 0))
            writer.u32(0)
        }

        let fieldIdsOffset = writer.count
        for field in fields {
            writer.u16(UInt16(typeIndex[field.owner] ?? 0))
            writer.u16(UInt16(typeIndex[field.type] ?? 0))
            writer.u32(UInt32(stringIndex[field.name] ?? 0))
        }

        let methodIdsOffset = writer.count
        for method in methods {
            writer.u16(UInt16(typeIndex[method.owner] ?? 0))
            writer.u16(UInt16(protoIndex(method.descriptor)))
            writer.u32(UInt32(stringIndex[method.name] ?? 0))
        }

        let classDefsOffset = writer.count
        for testClass in sortedClasses {
            writer.u32(UInt32(typeIndex[testClass.name] ?? 0))
            writer.u32(0x0001)
            writer.u32(UInt32(typeIndex[testClass.superName] ?? 0))
            writer.u32(0)
            writer.u32(0xFFFF_FFFF)
            writer.u32(0)
            writer.u32(0)
            writer.u32(0)
        }

        let dataOffset = writer.count
        var typeListCount = 0
        var firstTypeList = 0
        var codeCount = 0
        var firstCode = 0
        var firstClassData = 0

        // String data
        var stringOffsets: [Int] = []
        for text in strings {
            stringOffsets.append(writer.count)
            let utf16Count = text.utf16.count
            writer.uleb128(UInt32(utf16Count))
            for byte in Array(text.utf8) { writer.u8(byte) }
            writer.u8(0)
        }

        // Parameter type lists
        var parameterOffsets = [Int](repeating: 0, count: protos.count)
        for (index, proto) in protos.enumerated() where !proto.parameters.isEmpty {
            writer.align4()
            parameterOffsets[index] = writer.count
            if firstTypeList == 0 { firstTypeList = writer.count }
            typeListCount += 1
            writer.u32(UInt32(proto.parameters.count))
            for parameter in proto.parameters {
                writer.u16(UInt16(typeIndex[parameter] ?? 0))
            }
        }

        // Code items
        var codeOffsets: [String: Int] = [:]
        for method in methods {
            let key = keyText(method.owner, method.name, method.descriptor)
            guard let definition = methodSources[key] else { continue }
            let words = definition.code(pools)
            guard !words.isEmpty else { continue }

            writer.align4()
            codeOffsets[key] = writer.count
            if firstCode == 0 { firstCode = writer.count }
            codeCount += 1
            writer.u16(UInt16(definition.registers))
            writer.u16(UInt16(argumentWords(of: definition.descriptor, isStatic: definition.isStatic)))
            writer.u16(UInt16(outgoingWords(words)))
            writer.u16(UInt16(definition.tries.count))
            writer.u32(0)
            writer.u32(UInt32(words.count))
            for word in words { writer.u16(word) }
            if words.count % 2 == 1 { writer.u16(0) }
            if !definition.tries.isEmpty {
                let triesStart = writer.count
                writer.reserve(definition.tries.count * 8)
                let handlersStart = writer.count
                writer.uleb128(UInt32(definition.tries.count))
                var handlerOffsets: [Int] = []
                for block in definition.tries {
                    handlerOffsets.append(writer.count - handlersStart)
                    if let type = block.type {
                        writer.sleb128(1)
                        writer.uleb128(UInt32(typeIndex[type] ?? 0))
                        writer.uleb128(UInt32(block.address))
                    } else {
                        writer.sleb128(0)
                        writer.uleb128(UInt32(block.address))
                    }
                }
                for (index, block) in definition.tries.enumerated() {
                    let base = triesStart + index * 8
                    writer.patchU32(UInt32(block.start), at: base)
                    writer.patchU16(UInt16(block.count), at: base + 4)
                    writer.patchU16(UInt16(handlerOffsets[index]), at: base + 6)
                }
            }
        }

        // Class data
        for (classIndex, testClass) in sortedClasses.enumerated() {
            let staticFields = testClass.fields
                .filter { $0.isStatic }
                .map { fieldIndex(testClass.name, $0.name, $0.type) }
                .sorted()
            let instanceFields = testClass.fields
                .filter { !$0.isStatic }
                .map { fieldIndex(testClass.name, $0.name, $0.type) }
                .sorted()
            let directMethods = testClass.methods
                .filter { $0.isDirect }
                .map { method -> (Int, TestMethod) in
                    (pools.methodIndex(testClass.name, method.name, method.descriptor), method)
                }
                .sorted { $0.0 < $1.0 }
            let virtualMethods = testClass.methods
                .filter { !$0.isDirect }
                .map { method -> (Int, TestMethod) in
                    (pools.methodIndex(testClass.name, method.name, method.descriptor), method)
                }
                .sorted { $0.0 < $1.0 }

            let classDataOffset = writer.count
            if classIndex == 0 { firstClassData = writer.count }
            writer.uleb128(UInt32(staticFields.count))
            writer.uleb128(UInt32(instanceFields.count))
            writer.uleb128(UInt32(directMethods.count))
            writer.uleb128(UInt32(virtualMethods.count))

            var previous = 0
            for index in staticFields {
                writer.uleb128(UInt32(index - previous))
                writer.uleb128(0x0009)
                previous = index
            }
            previous = 0
            for index in instanceFields {
                writer.uleb128(UInt32(index - previous))
                writer.uleb128(0x0001)
                previous = index
            }
            previous = 0
            for (index, method) in directMethods {
                writer.uleb128(UInt32(index - previous))
                writer.uleb128(method.isStatic ? 0x0009 : 0x10001)
                writer.uleb128(UInt32(codeOffsets[keyText(testClass.name, method.name, method.descriptor)] ?? 0))
                previous = index
            }
            previous = 0
            for (index, method) in virtualMethods {
                writer.uleb128(UInt32(index - previous))
                writer.uleb128(0x0001)
                writer.uleb128(UInt32(codeOffsets[keyText(testClass.name, method.name, method.descriptor)] ?? 0))
                previous = index
            }

            writer.patchU32(UInt32(classDataOffset), at: classDefsOffset + classIndex * 32 + 24)
        }

        // Map list: every section, where it starts and how many items it holds
        var mapEntries: [(type: UInt16, count: Int, offset: Int)] = [
            (0x0000, 1, 0),
            (0x0001, strings.count, stringIdsOffset),
            (0x0002, types.count, typeIdsOffset),
            (0x0003, protos.count, protoIdsOffset),
            (0x0004, fields.count, fieldIdsOffset),
            (0x0005, methods.count, methodIdsOffset),
            (0x0006, sortedClasses.count, classDefsOffset),
        ]
        if firstClassData != 0 {
            mapEntries.append((0x2000, sortedClasses.count, firstClassData))
        }
        if firstCode != 0 {
            mapEntries.append((0x2001, codeCount, firstCode))
        }
        if !stringOffsets.isEmpty {
            mapEntries.append((0x2002, stringOffsets.count, stringOffsets[0]))
        }
        if firstTypeList != 0 {
            mapEntries.append((0x1001, typeListCount, firstTypeList))
        }

        writer.align4()
        let mapListOffset = writer.count
        mapEntries.append((0x1000, 1, mapListOffset))
        mapEntries.sort { $0.offset < $1.offset }

        writer.u32(UInt32(mapEntries.count))
        for entry in mapEntries {
            writer.u16(entry.type)
            writer.u16(0)
            writer.u32(UInt32(entry.count))
            writer.u32(UInt32(entry.offset))
        }

        // Header and the offsets that depend on the data section
        let fileSize = writer.count

        for (index, offset) in stringOffsets.enumerated() {
            writer.patchU32(UInt32(offset), at: stringIdsOffset + index * 4)
        }
        for (index, offset) in parameterOffsets.enumerated() where offset != 0 {
            writer.patchU32(UInt32(offset), at: protoIdsOffset + index * 12 + 8)
        }

        writer.patchBytes([0x64, 0x65, 0x78, 0x0A, 0x30, 0x33, 0x35, 0x00], at: 0)
        writer.patchU32(UInt32(fileSize), at: 0x20)
        writer.patchU32(UInt32(headerSize), at: 0x24)
        writer.patchU32(0x1234_5678, at: 0x28)
        writer.patchU32(0, at: 0x2C)
        writer.patchU32(0, at: 0x30)
        writer.patchU32(0, at: 0x34)
        writer.patchU32(UInt32(mapListOffset), at: 0x34)
        writer.patchU32(UInt32(strings.count), at: 0x38)
        writer.patchU32(UInt32(stringIdsOffset), at: 0x3C)
        writer.patchU32(UInt32(types.count), at: 0x40)
        writer.patchU32(UInt32(typeIdsOffset), at: 0x44)
        writer.patchU32(UInt32(protos.count), at: 0x48)
        writer.patchU32(UInt32(protoIdsOffset), at: 0x4C)
        writer.patchU32(UInt32(fields.count), at: 0x50)
        writer.patchU32(UInt32(fieldIdsOffset), at: 0x54)
        writer.patchU32(UInt32(methods.count), at: 0x58)
        writer.patchU32(UInt32(methodIdsOffset), at: 0x5C)
        writer.patchU32(UInt32(sortedClasses.count), at: 0x60)
        writer.patchU32(UInt32(classDefsOffset), at: 0x64)
        writer.patchU32(UInt32(fileSize - dataOffset), at: 0x68)
        writer.patchU32(UInt32(dataOffset), at: 0x6C)

        return Data(writer.bytes)
    }

    private static func keyText(_ owner: String, _ name: String, _ descriptor: String) -> String {
        "\(owner).\(name)\(descriptor)"
    }

    private static func split(_ descriptor: String) -> (parameters: [String], returnType: String) {
        let characters = Array(descriptor)
        var parameters: [String] = []
        var index = 0

        if index < characters.count, characters[index] == "(" { index += 1 }
        while index < characters.count, characters[index] != ")" {
            let start = index
            while index < characters.count, characters[index] == "[" { index += 1 }
            if index < characters.count, characters[index] == "L" {
                while index < characters.count, characters[index] != ";" { index += 1 }
                if index < characters.count { index += 1 }
            } else {
                index += 1
            }
            parameters.append(String(characters[start..<min(index, characters.count)]))
        }

        if index < characters.count, characters[index] == ")" { index += 1 }
        return (parameters, String(characters[index...]))
    }

    private static func shorty(_ returnType: String, _ parameters: [String]) -> String {
        func letter(_ descriptor: String) -> String {
            guard let first = descriptor.first else { return "L" }
            switch first {
            case "Z", "B", "C", "S", "I", "J", "F", "D", "V":
                return String(first)
            default:
                return "L"
            }
        }
        return letter(returnType) + parameters.map(letter).joined()
    }

    private static func utf16Less(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf16)
        let right = Array(rhs.utf16)
        for index in 0..<min(left.count, right.count) where left[index] != right[index] {
            return left[index] < right[index]
        }
        return left.count < right.count
    }

    private static func argumentWords(of descriptor: String, isStatic: Bool) -> Int {
        var words = isStatic ? 0 : 1
        for parameter in split(descriptor).parameters {
            words += (parameter == "J" || parameter == "D") ? 2 : 1
        }
        return words
    }

    private static func outgoingWords(_ words: [UInt16]) -> Int {
        var index = 0
        var maximum = 0
        while index < words.count {
            if Dalvik.isPayloadMarker(words[index]) { break }
            guard let op = Dalvik.operation(units: words, at: index) else { break }
            switch op.opcode {
            case 0x24, 0x25, 0x6E...0x72, 0x74...0x78:
                maximum = max(maximum, op.arguments.count)
            default:
                break
            }
            index += max(op.width, 1)
        }
        return maximum
    }
}

// MARK: - Bytecode for the test program

private struct CodeWriter {
    var words: [UInt16] = []

    /// 10x, 11x: one register in the low byte of the second half.
    mutating func one(_ opcode: UInt16) {
        words.append(opcode)
    }

    mutating func reg(_ opcode: UInt16, _ a: Int) {
        words.append(opcode | UInt16(a) << 8)
    }

    /// 12x: vA, vB
    mutating func pair(_ opcode: UInt16, _ a: Int, _ b: Int) {
        words.append(opcode | UInt16(a) << 8 | UInt16(b) << 12)
    }

    /// 11n: vA, #+B
    mutating func nibble(_ opcode: UInt16, _ a: Int, _ literal: Int) {
        words.append(opcode | UInt16(a) << 8 | UInt16(literal & 0xF) << 12)
    }

    /// 21s: vAA, #+BBBB
    mutating func short(_ opcode: UInt16, _ a: Int, _ literal: Int) {
        words.append(opcode | UInt16(a) << 8)
        words.append(UInt16(truncatingIfNeeded: literal))
    }

    /// 21c: vAA, kind@BBBB
    mutating func type(_ opcode: UInt16, _ a: Int, _ index: Int) {
        words.append(opcode | UInt16(a) << 8)
        words.append(UInt16(index))
    }

    mutating func constantString(_ a: Int, _ index: Int) {
        type(0x1A, a, index)
    }

    /// 22c: vA, vB, field@CCCC
    mutating func field(_ opcode: UInt16, _ a: Int, _ b: Int, _ index: Int) {
        words.append(opcode | UInt16(a) << 8 | UInt16(b) << 12)
        words.append(UInt16(index))
    }

    mutating func field(_ opcode: UInt16, _ a: Int, _ index: Int) {
        words.append(opcode | UInt16(a) << 8)
        words.append(UInt16(index))
    }

    /// 22c: vA, vB, type@CCCC
    mutating func array(_ opcode: UInt16, _ a: Int, _ b: Int, _ index: Int) {
        field(opcode, a, b, index)
    }

    /// 23x: vAA, vBB, vCC
    mutating func binary(_ opcode: UInt16, _ a: Int, _ b: Int, _ c: Int) {
        words.append(opcode | UInt16(a) << 8)
        words.append(UInt16(b) | UInt16(c) << 8)
    }

    /// 22b: vAA, vBB, #+CC
    mutating func literal8(_ opcode: UInt16, _ a: Int, _ b: Int, _ literal: Int) {
        words.append(opcode | UInt16(a) << 8)
        words.append(UInt16(b) | UInt16(literal & 0xFF) << 8)
    }

    /// 22t: vA, vB, +CCCC
    mutating func branch(_ opcode: UInt16, _ a: Int, _ b: Int, _ offset: Int) {
        words.append(opcode | UInt16(a) << 8 | UInt16(b) << 12)
        words.append(UInt16(truncatingIfNeeded: offset))
    }

    /// 10t: +AA
    mutating func jump(_ opcode: UInt16, _ offset: Int) {
        words.append(opcode | UInt16(truncatingIfNeeded: offset) << 8)
    }

    /// 35c: {vC, vD, vE, vF, vG}, kind@BBBB
    mutating func invoke(_ opcode: UInt16, _ registers: [Int], _ index: Int) {
        let g = registers.count > 4 ? registers[4] : 0
        words.append(opcode | UInt16(g) << 8 | UInt16(registers.count) << 12)
        words.append(UInt16(index))

        var last: UInt16 = 0
        if registers.count > 0 { last |= UInt16(registers[0]) }
        if registers.count > 1 { last |= UInt16(registers[1]) << 4 }
        if registers.count > 2 { last |= UInt16(registers[2]) << 8 }
        if registers.count > 3 { last |= UInt16(registers[3]) << 12 }
        words.append(last)
    }
}

// MARK: - Bytes

private struct ByteWriter {
    var bytes: [UInt8] = []

    var count: Int { bytes.count }

    mutating func u8(_ value: UInt8) {
        bytes.append(value)
    }

    mutating func u16(_ value: UInt16) {
        bytes.append(UInt8(value & 0xFF))
        bytes.append(UInt8(value >> 8))
    }

    mutating func u32(_ value: UInt32) {
        bytes.append(UInt8(value & 0xFF))
        bytes.append(UInt8((value >> 8) & 0xFF))
        bytes.append(UInt8((value >> 16) & 0xFF))
        bytes.append(UInt8((value >> 24) & 0xFF))
    }

    mutating func uleb128(_ value: UInt32) {
        var remaining = value
        repeat {
            var byte = UInt8(remaining & 0x7F)
            remaining >>= 7
            if remaining != 0 { byte |= 0x80 }
            bytes.append(byte)
        } while remaining != 0
    }

    mutating func sleb128(_ value: Int32) {
        var remaining = value
        var more = true
        while more {
            var byte = UInt8(remaining & 0x7F)
            remaining >>= 7
            let signBit = (byte & 0x40) != 0
            if (remaining == 0 && !signBit) || (remaining == -1 && signBit) {
                more = false
            } else {
                byte |= 0x80
            }
            bytes.append(byte)
        }
    }

    mutating func reserve(_ length: Int) {
        bytes.append(contentsOf: [UInt8](repeating: 0, count: max(length, 0)))
    }

    mutating func align4() {
        while bytes.count % 4 != 0 { bytes.append(0) }
    }

    mutating func patchU32(_ value: UInt32, at offset: Int) {
        guard offset >= 0, offset + 4 <= bytes.count else { return }
        bytes[offset] = UInt8(value & 0xFF)
        bytes[offset + 1] = UInt8((value >> 8) & 0xFF)
        bytes[offset + 2] = UInt8((value >> 16) & 0xFF)
        bytes[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

    mutating func patchU16(_ value: UInt16, at offset: Int) {
        guard offset >= 0, offset + 2 <= bytes.count else { return }
        bytes[offset] = UInt8(value & 0xFF)
        bytes[offset + 1] = UInt8((value >> 8) & 0xFF)
    }

    mutating func patchBytes(_ patch: [UInt8], at offset: Int) {
        guard offset >= 0, offset + patch.count <= bytes.count else { return }
        for (index, byte) in patch.enumerated() {
            bytes[offset + index] = byte
        }
    }
}
