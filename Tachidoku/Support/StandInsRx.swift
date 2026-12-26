//
//  StandInsRx.swift
//  Yomu
//
//  RxJava as extensions call it, RxJava 2 and 3: sources that make values now,
//  the operator chains built on them, subjects, disposables and schedulers. The
//  interpreter runs one call at a time, so every chain runs when it is subscribed,
//  in the order a synchronous scheduler would run it: a blocking request inside
//  `fromCallable` happens before the map and observe callbacks after it.
//

import Foundation

// MARK: - Payloads

final class NativeRxStream {
    /// Produces the values a subscription sees, or throws the failure it sees.
    let producer: (VirtualMachine) throws -> [UInt32]
    /// False for a stream that never completes (Observable.never).
    let completes: Bool

    init(completes: Bool = true, _ producer: @escaping (VirtualMachine) throws -> [UInt32]) {
        self.producer = producer
        self.completes = completes
    }
}

final class NativeRxDisposable {
    var disposed = false
    /// An Action to run when dispose is called.
    var onDispose: UInt32 = 0
}

final class NativeRxComposite {
    var disposables: [UInt32] = []
    var disposed = false
}

final class NativeRxEmitter {
    var values: [UInt32] = []
    var failure: String?
    var completed = false
    var disposed = false
}

final class NativeRxSubjectState {
    var values: [UInt32] = []
    var latest: UInt32 = 0
    var hasLatest = false
    var completed = false
    var failure: String?
    var isBehavior = false
}

final class NativeRxSubject {
    let state: NativeRxSubjectState

    init(behavior: Bool) {
        state = NativeRxSubjectState()
        state.isBehavior = behavior
    }
}

final class NativeRxScheduler {
    let name: String

    init(_ name: String) {
        self.name = name
    }
}

final class NativeRxThrowable {
    let type: String
    let message: String?

    init(_ type: String, _ message: String?) {
        self.type = type
        self.message = message
    }
}

private struct RxFlavor {
    let core: String
    let functions: String
    let schedulerPackage: String
    let androidSchedulers: String
    let disposables: String
    let subjects: String
}

// MARK: - Calling lambdas and streams

extension VirtualMachine {
    /// Calls a function object an extension handed to a Java-style API. A Kotlin lambda
    /// converted to a Java interface implements the interface's method; one written
    /// for Kotlin's own functions answers `invoke`.
    func callLambda(_ handle: UInt32, _ arguments: [RuntimeValue]) throws -> RuntimeValue {
        guard handle != 0 else {
            throw InterpreterError.nullReference("callback")
        }
        let objectCount = arguments.count
        let objectArguments = String(repeating: "Ljava/lang/Object;", count: objectCount)
        let candidates: [(String, String)]
        switch objectCount {
        case 0:
            candidates = [
                ("invoke", "()Ljava/lang/Object;"),
                ("run", "()V"),
                ("call", "()V"),
                ("call", "()Ljava/lang/Object;"),
                ("onComplete", "()V"),
                ("onSuccess", "()V"),
            ]
        case 1:
            candidates = [
                ("invoke", "(Ljava/lang/Object;)Ljava/lang/Object;"),
                ("invoke", "(Lkotlin/coroutines/Continuation;)Ljava/lang/Object;"),
                ("invokeSuspend", "(Ljava/lang/Object;)Ljava/lang/Object;"),
                ("apply", "(Ljava/lang/Object;)Ljava/lang/Object;"),
                ("call", "(Ljava/lang/Object;)Ljava/lang/Object;"),
                ("call", "(Ljava/lang/Object;)V"),
                ("accept", "(Ljava/lang/Object;)V"),
                ("apply", "(Ljava/lang/Object;)V"),
                ("test", "(Ljava/lang/Object;)Z"),
                ("onNext", "(Ljava/lang/Object;)V"),
                ("onSuccess", "(Ljava/lang/Object;)V"),
                ("onError", "(Ljava/lang/Object;)V"),
                ("test", "(Ljava/lang/Throwable;)Z"),
            ]
        default:
            candidates = [
                ("invoke", "(\(objectArguments))Ljava/lang/Object;"),
                ("apply", "(\(objectArguments))Ljava/lang/Object;"),
                ("call", "(\(objectArguments))Ljava/lang/Object;"),
                ("accept", "(\(objectArguments))V"),
                ("invoke", "(\(objectArguments))V"),
                ("call", "(\(objectArguments))V"),
            ]
        }
        for (method, descriptor) in candidates
        where responds(to: method, descriptor: descriptor, on: handle) {
            return try call(
                method: method,
                descriptor: descriptor,
                on: handle,
                arguments: arguments
            ).value
        }
        for (method, descriptor) in candidates {
            if let outcome = try? call(
                method: method,
                descriptor: descriptor,
                on: handle,
                arguments: arguments
            ) {
                return outcome.value
            }
        }
        throw InterpreterError.missingMethod("callback.\(candidates.first?.0 ?? "invoke")\(candidates.first?.1 ?? "")")
    }

    func rxStream(_ handle: UInt32) throws -> NativeRxStream {
        if let stream = payload(at: handle, as: NativeRxStream.self) { return stream }
        if let subject = payload(at: handle, as: NativeRxSubject.self) {
            return NativeRxStream(completes: subject.state.completed) { _ in
                let state = subject.state
                if let failure = state.failure {
                    throw InterpreterError.javaException(failure)
                }
                if state.isBehavior {
                    return state.hasLatest ? [state.latest] : []
                }
                return state.values
            }
        }
        throw InterpreterError.malformed("an Rx operator on a value that is not a stream")
    }

    /// A throwable object for a failure an operator or a source raised.
    func rxThrowable(for error: Error) -> UInt32 {
        let type: String
        let message: String
        if let failure = error as? InterpreterError {
            type = failure.thrownType
            message = failure.thrownMessage
        } else {
            type = "java.lang.Exception"
            message = error.localizedDescription
        }
        return allocateForeign(type, NativeThrowable(message.isEmpty ? nil : message))
    }

    /// The error a throwable object stands for, as the interpreter's own exception.
    func rxError(from handle: UInt32) -> InterpreterError {
        if let known = payload(at: handle, as: NativeRxThrowable.self) {
            return InterpreterError.javaException(
                known.message.map { "\(known.type): \($0)" } ?? "\(known.type):"
            )
        }
        var type = "java.lang.Exception"
        if case .instance(let instance)? = object(at: handle) {
            type = instance.className
        }
        let message = self.message(of: handle) ?? ""
        return InterpreterError.javaException(
            message.isEmpty ? "\(type):" : "\(type): \(message)"
        )
    }

    /// Runs a stream as a subscription sees it, calling the extension's callbacks.
    func rxSubscribe(
        _ streamLike: UInt32,
        onNext: UInt32,
        onError: UInt32,
        onComplete: UInt32,
        disposableClass: String
    ) throws -> UInt32 {
        let stream = try rxStream(streamLike)
        let disposable = allocateForeign(disposableClass, NativeRxDisposable())
        do {
            let values = try stream.producer(self)
            for value in values where onNext != 0 {
                _ = try callLambda(onNext, [.object(value)])
            }
            if stream.completes, onComplete != 0 {
                _ = try callLambda(onComplete, [])
            }
        } catch {
            if onError != 0 {
                let throwable = rxThrowable(for: error)
                _ = try callLambda(onError, [.object(throwable)])
            } else {
                if let failure = error as? InterpreterError {
                    throw failure
                }
                throw InterpreterError.javaException(error.localizedDescription)
            }
        }
        return disposable
    }
}

// MARK: - Stand-ins

extension VirtualMachine {
    func installRxStandIns() {
        let flavors: [RxFlavor] = [
            RxFlavor(
                core: "io.reactivex",
                functions: "io.reactivex.functions",
                schedulerPackage: "io.reactivex.schedulers",
                androidSchedulers: "io.reactivex.android.schedulers",
                disposables: "io.reactivex.disposables",
                subjects: "io.reactivex.subjects"
            ),
            RxFlavor(
                core: "io.reactivex.rxjava3.core",
                functions: "io.reactivex.rxjava3.functions",
                schedulerPackage: "io.reactivex.rxjava3.schedulers",
                androidSchedulers: "io.reactivex.rxjava3.android.schedulers",
                disposables: "io.reactivex.rxjava3.disposables",
                subjects: "io.reactivex.rxjava3.subjects"
            ),
        ]

        for flavor in flavors {
            installRxFlavor(flavor)
        }
    }

    private func installRxFlavor(_ flavor: RxFlavor) {
        func descriptor(_ name: String) -> String {
            "L" + name.replacingOccurrences(of: ".", with: "/") + ";"
        }

        let observable = "\(flavor.core).Observable"
        let flowable = "\(flavor.core).Flowable"
        let single = "\(flavor.core).Single"
        let completer = "\(flavor.core).Completable"
        let maybe = "\(flavor.core).Maybe"
        let observer = "\(flavor.core).Observer"
        let observableSource = "\(flavor.core).ObservableSource"
        let singleSource = "\(flavor.core).SingleSource"
        let completableSource = "\(flavor.core).CompletableSource"
        let maybeSource = "\(flavor.core).MaybeSource"

        let od = descriptor(observable)
        let fd = descriptor(flowable)
        let sd = descriptor(single)
        let cd = descriptor(completer)
        let md = descriptor(maybe)
        let observerD = descriptor(observer)
        let observableSourceD = descriptor(observableSource)
        let singleSourceD = descriptor(singleSource)
        let completableSourceD = descriptor(completableSource)
        let maybeSourceD = descriptor(maybeSource)

        let function = descriptor("\(flavor.functions).Function")
        let predicate = descriptor("\(flavor.functions).Predicate")
        let consumer = descriptor("\(flavor.functions).Consumer")
        let action = descriptor("\(flavor.functions).Action")
        let biFunction = descriptor("\(flavor.functions).BiFunction")
        let callable = "Ljava/util/concurrent/Callable;"
        let runnable = "Ljava/lang/Runnable;"
        let disposable = "\(flavor.disposables).Disposable"
        let disposableD = descriptor(disposable)
        let composite = "\(flavor.disposables).CompositeDisposable"
        let disposables = "\(flavor.disposables).Disposables"
        let scheduler = "\(flavor.core).Scheduler"
        let schedulerD = descriptor(scheduler)
        let androidSchedulers = "\(flavor.androidSchedulers).AndroidSchedulers"
        let schedulers = "\(flavor.schedulerPackage).Schedulers"
        let timeUnit = "Ljava/util/concurrent/TimeUnit;"
        let throwable = "Ljava/lang/Throwable;"
        let objectD = "Ljava/lang/Object;"
        let backpressure = descriptor("\(flavor.core).BackpressureStrategy")

        // MARK: Streams as values

        func streamHandle(_ className: String, _ stream: NativeRxStream) -> UInt32 {
            allocateForeign(className, stream)
        }

        func mapStream(
            _ arguments: [UInt32],
            _ owner: String,
            _ name: String
        ) throws -> UInt32 {
            let stream = try rxStream(arguments[0])
            let transform = handle(arguments, 1)
            return streamHandle(owner, NativeRxStream { vm in
                try stream.producer(vm).map { value in
                    vm.runtimeHandle(try vm.callLambda(transform, [.object(value)]))
                }
            })
        }

        func flatten(
            _ arguments: [UInt32],
            _ owner: String,
            transform: UInt32,
            pickIterable: Bool = false
        ) throws -> UInt32 {
            let stream = try rxStream(arguments[0])
            return streamHandle(owner, NativeRxStream { vm in
                var output: [UInt32] = []
                for value in try stream.producer(vm) {
                    let produced = vm.runtimeHandle(try vm.callLambda(transform, [.object(value)]))
                    if produced == 0 { continue }
                    if pickIterable {
                        output.append(contentsOf: vm.elements(of: produced) ?? [])
                    } else if let inner = try? vm.rxStream(produced) {
                        output.append(contentsOf: try inner.producer(vm))
                    } else {
                        output.append(produced)
                    }
                }
                return output
            })
        }

        func filterStream(
            _ arguments: [UInt32],
            _ owner: String,
            keep passing: Bool
        ) throws -> UInt32 {
            let stream = try rxStream(arguments[0])
            let predicateHandle = handle(arguments, 1)
            return streamHandle(owner, NativeRxStream { vm in
                var output: [UInt32] = []
                for value in try stream.producer(vm) {
                    let result = try vm.callLambda(predicateHandle, [.object(value)])
                    let matched = vm.boolOf(vm.runtimeHandle(result))
                    if matched == passing { output.append(value) }
                }
                return output
            })
        }

        func catching(
            _ arguments: [UInt32],
            _ owner: String,
            fallback: UInt32?,
            mapper: UInt32?,
            fallbackItem: UInt32?
        ) throws -> UInt32 {
            let stream = try rxStream(arguments[0])
            return streamHandle(owner, NativeRxStream { vm in
                do {
                    return try stream.producer(vm)
                } catch {
                    if let fallbackItem { return [fallbackItem] }
                    let throwableHandle = vm.rxThrowable(for: error)
                    if let mapper {
                        let mapped = try vm.callLambda(mapper, [.object(throwableHandle)])
                        let result = vm.runtimeHandle(mapped)
                        if let fallbackStream = try? vm.rxStream(result) {
                            return try fallbackStream.producer(vm)
                        }
                        return result == 0 ? [] : [result]
                    }
                    if let fallback {
                        let produced = try vm.callLambda(fallback, [.object(throwableHandle)])
                        let result = vm.runtimeHandle(produced)
                        if let fallbackStream = try? vm.rxStream(result) {
                            return try fallbackStream.producer(vm)
                        }
                        return result == 0 ? [] : [result]
                    }
                    return []
                }
            })
        }

        func sideEffect(
            _ arguments: [UInt32],
            _ owner: String,
            callback: UInt32,
            onError: Bool
        ) throws -> UInt32 {
            let stream = try rxStream(arguments[0])
            return streamHandle(owner, NativeRxStream { vm in
                do {
                    let values = try stream.producer(vm)
                    if !onError, callback != 0 {
                        for value in values {
                            _ = try vm.callLambda(callback, [.object(value)])
                        }
                    }
                    return values
                } catch {
                    if onError, callback != 0 {
                        let throwableHandle = vm.rxThrowable(for: error)
                        _ = try vm.callLambda(callback, [.object(throwableHandle)])
                        return []
                    }
                    throw error
                }
            })
        }

        func afterTerminal(
            _ arguments: [UInt32],
            _ owner: String,
            callback: UInt32
        ) throws -> UInt32 {
            let stream = try rxStream(arguments[0])
            return streamHandle(owner, NativeRxStream { vm in
                do {
                    let values = try stream.producer(vm)
                    if callback != 0 { _ = try vm.callLambda(callback, []) }
                    return values
                } catch {
                    if callback != 0 { _ = try? vm.callLambda(callback, []) }
                    throw error
                }
            })
        }

        func blockingValues(_ arguments: [UInt32]) throws -> [UInt32] {
            try rxStream(arguments[0]).producer(self)
        }

        // MARK: Observable and Flowable

        for owner in [observable, flowable] {
            let ownerD = owner == observable ? od : fd

            // Sources
            register("\(owner).fromCallable(\(callable))\(ownerD)") { vm, args in
                let source = vm.handle(args, 0)
                let handle = vm.allocateForeign(owner, NativeRxStream { vm in
                    let outcome = try vm.callLambda(source, [])
                    let value = vm.runtimeHandle(outcome)
                    return value == 0 ? [] : [value]
                })
                return .object(handle)
            }
            register("\(owner).just(\(objectD))\(ownerD)") { vm, args in
                let value = vm.handle(args, 0)
                return .object(vm.allocateForeign(owner, NativeRxStream { _ in [value] }))
            }
            register("\(owner).just(\(objectD)\(objectD))\(ownerD)") { vm, args in
                let first = vm.handle(args, 0)
                let second = vm.handle(args, 1)
                return .object(vm.allocateForeign(owner, NativeRxStream { _ in [first, second] }))
            }
            register("\(owner).fromArray([Ljava/lang/Object;)\(ownerD)") { vm, args in
                var items: [UInt32] = []
                if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                    items = array.words
                }
                return .object(vm.allocateForeign(owner, NativeRxStream { _ in items }))
            }
            register("\(owner).fromIterable(Ljava/lang/Iterable;)\(ownerD)") { vm, args in
                let items = (try? vm.list(args, 0, "fromIterable").items) ?? []
                return .object(vm.allocateForeign(owner, NativeRxStream { _ in items }))
            }
            register("\(owner).empty()\(ownerD)") { vm, _ in
                .object(vm.allocateForeign(owner, NativeRxStream { _ in [] }))
            }
            register("\(owner).never()\(ownerD)") { vm, _ in
                .object(vm.allocateForeign(owner, NativeRxStream(completes: false) { _ in [] }))
            }
            register("\(owner).error(\(throwable))\(ownerD)") { vm, args in
                let failure = vm.rxError(from: vm.handle(args, 0))
                return .object(vm.allocateForeign(owner, NativeRxStream { _ in throw failure }))
            }
            register("\(owner).defer(\(callable))\(ownerD)") { vm, args in
                let factory = vm.handle(args, 0)
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    let outcome = try vm.callLambda(factory, [])
                    let source = vm.runtimeHandle(outcome)
                    return try vm.rxStream(source).producer(vm)
                }))
            }
            let emitterName = owner == observable ? "ObservableEmitter" : "FlowableEmitter"
            let onSubscribeName = owner == observable ? "ObservableOnSubscribe" : "FlowableOnSubscribe"
            let emitterD = descriptor("\(flavor.core).\(emitterName)")
            let createKey = owner == observable
                ? "\(owner).create(\(descriptor("\(flavor.core).\(onSubscribeName)")))\(ownerD)"
                : "\(owner).create(\(descriptor("\(flavor.core).\(onSubscribeName)"))\(backpressure))\(ownerD)"
            register(createKey) { vm, args in
                let callback = vm.handle(args, 0)
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    let emitter = vm.allocateForeign("\(flavor.core).\(emitterName)", NativeRxEmitter())
                    let subscriptionTypes = [
                        "(\(emitterD))V",
                        "(Ljava/lang/Object;)V",
                    ]
                    for type in subscriptionTypes
                    where vm.responds(to: "subscribe", descriptor: type, on: callback) {
                        _ = try vm.call(method: "subscribe", descriptor: type, on: callback, arguments: [.object(emitter)])
                        break
                    }
                    guard let state = vm.payload(at: emitter, as: NativeRxEmitter.self) else { return [] }
                    if let failure = state.failure {
                        throw InterpreterError.javaException(failure)
                    }
                    return state.values
                }))
            }

            // Schedulers and time are answered in order, so they hand the same values on.
            for method in ["subscribeOn", "observeOn", "unsubscribeOn"] {
                register("\(owner).\(method)(\(schedulerD))\(ownerD)") { vm, args in
                    .object(vm.handle(args, 0))
                }
            }
            for ownerName in [owner] {
                for descriptorText in [
                    "(J\(timeUnit))\(ownerD)",
                    "(J\(timeUnit)\(schedulerD))\(ownerD)",
                ] {
                    register("\(ownerName).delay\(descriptorText)") { vm, args in
                        .object(vm.handle(args, 0))
                    }
                }
                register("\(ownerName).timeout(J\(timeUnit))\(ownerD)") { vm, args in
                    .object(vm.handle(args, 0))
                }
                register("\(ownerName).timeout(J\(timeUnit)\(schedulerD))\(ownerD)") { vm, args in
                    .object(vm.handle(args, 0))
                }
            }

            // Operators that change or shape the values
            register("\(owner).map(\(function))\(ownerD)") { vm, args in
                .object(try mapStream(args, owner, "map"))
            }
            register("\(owner).flatMap(\(function))\(ownerD)") { vm, args in
                .object(try flatten(args, owner, transform: vm.handle(args, 1)))
            }
            register("\(owner).concatMap(\(function))\(ownerD)") { vm, args in
                .object(try flatten(args, owner, transform: vm.handle(args, 1)))
            }
            register("\(owner).switchMap(\(function))\(ownerD)") { vm, args in
                .object(try flatten(args, owner, transform: vm.handle(args, 1)))
            }
            register("\(owner).flatMapIterable(\(function))\(ownerD)") { vm, args in
                .object(try flatten(args, owner, transform: vm.handle(args, 1), pickIterable: true))
            }
            for flatType in [singleSource, completableSource, maybeSource] {
                let typeDescriptor = descriptor(flatType)
                let suffix = flatType.split(separator: ".").last.map(String.init) ?? ""
                let resultName = "flatMap\(suffix.replacingOccurrences(of: "Source", with: ""))"
                let resultType: String
                switch suffix {
                case "SingleSource": resultType = sd
                case "CompletableSource": resultType = cd
                default: resultType = md
                }
                register("\(owner).\(resultName)(\(function))\(resultType)") { vm, args in
                    let stream = try vm.rxStream(args[safe: 0])
                    let transform = vm.handle(args, 1)
                    let className = flatType == singleSource ? single : (flatType == completableSource ? completer : maybe)
                    return .object(vm.allocateForeign(className, NativeRxStream { vm in
                        var output: [UInt32] = []
                        for value in try stream.producer(vm) {
                            let produced = vm.runtimeHandle(try vm.callLambda(transform, [.object(value)]))
                            if let inner = try? vm.rxStream(produced) {
                                output.append(contentsOf: try inner.producer(vm))
                            }
                        }
                        return output
                    }))
                }
            }
            register("\(owner).filter(\(predicate))\(ownerD)") { vm, args in
                .object(try filterStream(args, owner, keep: true))
            }
            register("\(owner).filterNot(\(predicate))\(ownerD)") { vm, args in
                .object(try filterStream(args, owner, keep: false))
            }
            register("\(owner).take(I)\(ownerD)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                let count = max(Int(vm.int(args, 1)), 0)
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    Array(try stream.producer(vm).prefix(count))
                }))
            }
            register("\(owner).skip(I)\(ownerD)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                let count = max(Int(vm.int(args, 1)), 0)
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    Array(try stream.producer(vm).dropFirst(count))
                }))
            }
            register("\(owner).takeLast(I)\(ownerD)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                let count = max(Int(vm.int(args, 1)), 0)
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    Array(try stream.producer(vm).suffix(count))
                }))
            }
            register("\(owner).distinct()\(ownerD)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    var seen = Set<UInt32>()
                    return try stream.producer(vm).filter { seen.insert($0).inserted }
                }))
            }
            register("\(owner).distinctUntilChanged()\(ownerD)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    var last: UInt32?
                    return try stream.producer(vm).filter { value in
                        defer { last = value }
                        return last != value
                    }
                }))
            }
            register("\(owner).toList()\(sd)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                return .object(vm.allocateForeign(single, NativeRxStream { vm in
                    [vm.listHandle(try stream.producer(vm))]
                }))
            }
            register("\(owner).toSingle()\(sd)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                return .object(vm.allocateForeign(single, NativeRxStream { vm in
                    let values = try stream.producer(vm)
                    guard let first = values.first else {
                        throw InterpreterError.javaException("NoSuchElementException: Sequence contains no elements")
                    }
                    return [first]
                }))
            }
            register("\(owner).toSingle(\(objectD))\(sd)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                let fallback = vm.handle(args, 1)
                return .object(vm.allocateForeign(single, NativeRxStream { vm in
                    let values = try stream.producer(vm)
                    return [values.first ?? fallback]
                }))
            }
            register("\(owner).firstOrError()\(sd)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                return .object(vm.allocateForeign(single, NativeRxStream { vm in
                    let values = try stream.producer(vm)
                    guard let first = values.first else {
                        throw InterpreterError.javaException("NoSuchElementException: Sequence contains no elements")
                    }
                    return [first]
                }))
            }
            register("\(owner).lastOrError()\(sd)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                return .object(vm.allocateForeign(single, NativeRxStream { vm in
                    let values = try stream.producer(vm)
                    guard let last = values.last else {
                        throw InterpreterError.javaException("NoSuchElementException: Sequence contains no elements")
                    }
                    return [last]
                }))
            }
            register("\(owner).singleOrError()\(sd)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                return .object(vm.allocateForeign(single, NativeRxStream { vm in
                    let values = try stream.producer(vm)
                    guard values.count == 1 else {
                        throw InterpreterError.javaException(
                            values.isEmpty
                                ? "NoSuchElementException: Sequence contains no elements"
                                : "IllegalArgumentException: Sequence contains more than one element"
                        )
                    }
                    return values
                }))
            }
            register("\(owner).toMaybe()\(md)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                return .object(vm.allocateForeign(maybe, NativeRxStream { vm in
                    Array(try stream.producer(vm).prefix(1))
                }))
            }
            register("\(owner).firstElement()\(md)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                return .object(vm.allocateForeign(maybe, NativeRxStream { vm in
                    Array(try stream.producer(vm).prefix(1))
                }))
            }
            register("\(owner).lastElement()\(md)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                return .object(vm.allocateForeign(maybe, NativeRxStream { vm in
                    Array(try stream.producer(vm).suffix(1))
                }))
            }
            register("\(owner).toCompletable()\(cd)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                return .object(vm.allocateForeign(completer, NativeRxStream { vm in
                    _ = try stream.producer(vm)
                    return []
                }))
            }
            register("\(owner).toFlowable(\(backpressure))\(fd)") { vm, args in
                .object(vm.handle(args, 0))
            }
            register("\(owner).isEmpty()\(sd)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                return .object(vm.allocateForeign(single, NativeRxStream { vm in
                    [vm.boxedBoolean(try stream.producer(vm).isEmpty)]
                }))
            }
            register("\(owner).count()\(sd)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                return .object(vm.allocateForeign(single, NativeRxStream { vm in
                    [vm.boxedLong(Int64(try stream.producer(vm).count))]
                }))
            }
            register("\(owner).any(\(predicate))\(sd)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                let predicateHandle = vm.handle(args, 1)
                return .object(vm.allocateForeign(single, NativeRxStream { vm in
                    for value in try stream.producer(vm) {
                        if vm.boolOf(vm.runtimeHandle(try vm.callLambda(predicateHandle, [.object(value)]))) {
                            return [vm.boxedBoolean(true)]
                        }
                    }
                    return [vm.boxedBoolean(false)]
                }))
            }
            register("\(owner).all(\(predicate))\(sd)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                let predicateHandle = vm.handle(args, 1)
                return .object(vm.allocateForeign(single, NativeRxStream { vm in
                    for value in try stream.producer(vm) {
                        if !vm.boolOf(vm.runtimeHandle(try vm.callLambda(predicateHandle, [.object(value)]))) {
                            return [vm.boxedBoolean(false)]
                        }
                    }
                    return [vm.boxedBoolean(true)]
                }))
            }
            register("\(owner).contains(\(objectD))\(sd)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                let wanted = vm.handle(args, 1)
                return .object(vm.allocateForeign(single, NativeRxStream { vm in
                    [vm.boxedBoolean(try stream.producer(vm).contains(wanted))]
                }))
            }

            // Side effects and recovery
            register("\(owner).doOnNext(\(consumer))\(ownerD)") { vm, args in
                .object(try sideEffect(args, owner, callback: vm.handle(args, 1), onError: false))
            }
            register("\(owner).doAfterNext(\(consumer))\(ownerD)") { vm, args in
                .object(try sideEffect(args, owner, callback: vm.handle(args, 1), onError: false))
            }
            register("\(owner).doOnError(\(consumer))\(ownerD)") { vm, args in
                .object(try sideEffect(args, owner, callback: vm.handle(args, 1), onError: true))
            }
            register("\(owner).doOnComplete(\(action))\(ownerD)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                let callback = vm.handle(args, 1)
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    let values = try stream.producer(vm)
                    if callback != 0 { _ = try vm.callLambda(callback, []) }
                    return values
                }))
            }
            register("\(owner).doOnSubscribe(\(consumer))\(ownerD)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                let callback = vm.handle(args, 1)
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    if callback != 0 {
                        let disposableHandle = vm.allocateForeign(disposable, NativeRxDisposable())
                        _ = try vm.callLambda(callback, [.object(disposableHandle)])
                    }
                    return try stream.producer(vm)
                }))
            }
            register("\(owner).doFinally(\(action))\(ownerD)") { vm, args in
                .object(try afterTerminal(args, owner, callback: vm.handle(args, 1)))
            }
            register("\(owner).doOnTerminate(\(action))\(ownerD)") { vm, args in
                .object(try afterTerminal(args, owner, callback: vm.handle(args, 1)))
            }
            register("\(owner).onErrorReturn(\(function))\(ownerD)") { vm, args in
                .object(try catching(args, owner, fallback: nil, mapper: vm.handle(args, 1), fallbackItem: nil))
            }
            register("\(owner).onErrorReturnItem(\(objectD))\(ownerD)") { vm, args in
                .object(try catching(args, owner, fallback: nil, mapper: nil, fallbackItem: vm.handle(args, 1)))
            }
            register("\(owner).onErrorResumeNext(\(function))\(ownerD)") { vm, args in
                .object(try catching(args, owner, fallback: nil, mapper: vm.handle(args, 1), fallbackItem: nil))
            }
            register("\(owner).onErrorResumeNext(\(observableSourceD))\(ownerD)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                let fallback = try vm.rxStream(args[safe: 1])
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    do { return try stream.producer(vm) } catch { return try fallback.producer(vm) }
                }))
            }
            register("\(owner).onErrorComplete()\(ownerD)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    (try? stream.producer(vm)) ?? []
                }))
            }
            register("\(owner).retry()\(ownerD)") { vm, args in
                .object(vm.handle(args, 0))
            }
            register("\(owner).retry(I)\(ownerD)") { vm, args in
                .object(vm.handle(args, 0))
            }
            register("\(owner).cache()\(ownerD)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                var cached: [UInt32]?
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    if let cached { return cached }
                    let values = try stream.producer(vm)
                    cached = values
                    return values
                }))
            }
            register("\(owner).share()\(ownerD)") { vm, args in
                .object(vm.handle(args, 0))
            }
            register("\(owner).startWith(\(observableSourceD))\(ownerD)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                let prefix = try vm.rxStream(args[safe: 1])
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    try prefix.producer(vm) + stream.producer(vm)
                }))
            }
            register("\(owner).startWith(\(objectD))\(ownerD)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                let first = vm.handle(args, 1)
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    [first] + (try stream.producer(vm))
                }))
            }
            register("\(owner).concatWith(\(observableSourceD))\(ownerD)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                let next = try vm.rxStream(args[safe: 1])
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    try stream.producer(vm) + next.producer(vm)
                }))
            }
            register("\(owner).mergeWith(\(observableSourceD))\(ownerD)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                let next = try vm.rxStream(args[safe: 1])
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    try stream.producer(vm) + next.producer(vm)
                }))
            }
            register("\(owner).zipWith(\(observableSourceD)\(biFunction))\(ownerD)") { vm, args in
                let left = try vm.rxStream(args[safe: 0])
                let right = try vm.rxStream(args[safe: 1])
                let combine = vm.handle(args, 2)
                return .object(vm.allocateForeign(owner, NativeRxStream { vm in
                    let a = try left.producer(vm)
                    let b = try right.producer(vm)
                    var output: [UInt32] = []
                    for (firstItem, secondItem) in zip(a, b) {
                        let outcome = try vm.callLambda(combine, [.object(firstItem), .object(secondItem)])
                        output.append(vm.runtimeHandle(outcome))
                    }
                    return output
                }))
            }
            register("\(owner).flatMapSingle(\(function))\(sd)") { vm, args in
                let stream = try vm.rxStream(args[safe: 0])
                let transform = vm.handle(args, 1)
                return .object(vm.allocateForeign(single, NativeRxStream { vm in
                    var output: [UInt32] = []
                    for value in try stream.producer(vm) {
                        let produced = vm.runtimeHandle(try vm.callLambda(transform, [.object(value)]))
                        if let inner = try? vm.rxStream(produced) {
                            output.append(contentsOf: try inner.producer(vm))
                        }
                    }
                    return output
                }))
            }

            // Subscription and blocking terminals
            register("\(owner).subscribe(\(consumer))\(disposableD)") { vm, args in
                let disposableHandle = try vm.rxSubscribe(
                    args[safe: 0],
                    onNext: vm.handle(args, 1),
                    onError: 0,
                    onComplete: 0,
                    disposableClass: disposable
                )
                return .object(disposableHandle)
            }
            register("\(owner).subscribe(\(consumer)\(consumer))\(disposableD)") { vm, args in
                let disposableHandle = try vm.rxSubscribe(
                    args[safe: 0],
                    onNext: vm.handle(args, 1),
                    onError: vm.handle(args, 2),
                    onComplete: 0,
                    disposableClass: disposable
                )
                return .object(disposableHandle)
            }
            register("\(owner).subscribe(\(consumer)\(consumer)\(action))\(disposableD)") { vm, args in
                let disposableHandle = try vm.rxSubscribe(
                    args[safe: 0],
                    onNext: vm.handle(args, 1),
                    onError: vm.handle(args, 2),
                    onComplete: vm.handle(args, 3),
                    disposableClass: disposable
                )
                return .object(disposableHandle)
            }
            register("\(owner).subscribe()\(disposableD)") { vm, args in
                let disposableHandle = try vm.rxSubscribe(
                    args[safe: 0],
                    onNext: 0,
                    onError: 0,
                    onComplete: 0,
                    disposableClass: disposable
                )
                return .object(disposableHandle)
            }
            register("\(owner).subscribe(\(observerD))\(disposableD)") { vm, args in
                let disposableHandle = try vm.subscribeObserver(args[safe: 0], observer: args[safe: 1], disposableClass: disposable, disposableD: disposableD)
                return .object(disposableHandle)
            }
            register("\(owner).subscribeWith(\(observerD))\(observerD)") { vm, args in
                _ = try vm.subscribeObserver(args[safe: 0], observer: args[safe: 1], disposableClass: disposable, disposableD: disposableD)
                return .object(args[safe: 1])
            }
            register("\(owner).blockingSubscribe()V") { vm, args in
                _ = try vm.rxStream(args[safe: 0]).producer(vm)
                return .void
            }
            register("\(owner).blockingSubscribe(\(consumer))V") { vm, args in
                let callback = vm.handle(args, 1)
                for value in try vm.rxStream(args[safe: 0]).producer(vm) {
                    _ = try vm.callLambda(callback, [.object(value)])
                }
                return .void
            }
            register("\(owner).blockingSubscribe(\(consumer)\(consumer))V") { vm, args in
                do {
                    let values = try vm.rxStream(args[safe: 0]).producer(vm)
                    for value in values {
                        _ = try vm.callLambda(vm.handle(args, 1), [.object(value)])
                    }
                } catch {
                    let throwable = vm.rxThrowable(for: error)
                    _ = try vm.callLambda(vm.handle(args, 2), [.object(throwable)])
                }
                return .void
            }
            register("\(owner).blockingForEach(\(consumer))V") { vm, args in
                let callback = vm.handle(args, 1)
                for value in try vm.rxStream(args[safe: 0]).producer(vm) {
                    _ = try vm.callLambda(callback, [.object(value)])
                }
                return .void
            }
            register("\(owner).blockingFirst()\(objectD)") { vm, args in
                guard let first = try vm.rxStream(args[safe: 0]).producer(vm).first else {
                    throw InterpreterError.javaException("NoSuchElementException: Sequence contains no elements")
                }
                return .object(first)
            }
            register("\(owner).blockingLast()\(objectD)") { vm, args in
                guard let last = try vm.rxStream(args[safe: 0]).producer(vm).last else {
                    throw InterpreterError.javaException("NoSuchElementException: Sequence contains no elements")
                }
                return .object(last)
            }
            register("\(owner).blockingIterable()Ljava/lang/Iterable;") { vm, args in
                .object(vm.listHandle(try vm.rxStream(args[safe: 0]).producer(vm)))
            }
        }

        // MARK: Single

        register("\(single).fromCallable(\(callable))\(sd)") { vm, args in
            let source = vm.handle(args, 0)
            return .object(vm.allocateForeign(single, NativeRxStream { vm in
                let value = vm.runtimeHandle(try vm.callLambda(source, []))
                return value == 0 ? [] : [value]
            }))
        }
        register("\(single).just(\(objectD))\(sd)") { vm, args in
            let value = vm.handle(args, 0)
            return .object(vm.allocateForeign(single, NativeRxStream { _ in [value] }))
        }
        register("\(single).error(\(throwable))\(sd)") { vm, args in
            let failure = vm.rxError(from: vm.handle(args, 0))
            return .object(vm.allocateForeign(single, NativeRxStream { _ in throw failure }))
        }
        register("\(single).never()\(sd)") { vm, _ in
            .object(vm.allocateForeign(single, NativeRxStream(completes: false) { _ in [] }))
        }
        register("\(single).zip(\(singleSourceD)\(singleSourceD)\(biFunction))\(sd)") { vm, args in
            let left = try vm.rxStream(args[safe: 0])
            let right = try vm.rxStream(args[safe: 1])
            let combine = vm.handle(args, 2)
            return .object(vm.allocateForeign(single, NativeRxStream { vm in
                guard let a = try left.producer(vm).first, let b = try right.producer(vm).first else {
                    return []
                }
                return [vm.runtimeHandle(try vm.callLambda(combine, [.object(a), .object(b)]))]
            }))
        }
        for method in ["subscribeOn", "observeOn", "unsubscribeOn"] {
            register("\(single).\(method)(\(schedulerD))\(sd)") { vm, args in
                .object(vm.handle(args, 0))
            }
            register("\(completer).\(method)(\(schedulerD))\(cd)") { vm, args in
                .object(vm.handle(args, 0))
            }
            register("\(maybe).\(method)(\(schedulerD))\(md)") { vm, args in
                .object(vm.handle(args, 0))
            }
        }
        register("\(single).map(\(function))\(sd)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            let transform = vm.handle(args, 1)
            return .object(vm.allocateForeign(single, NativeRxStream { vm in
                guard let value = try stream.producer(vm).first else { return [] }
                return [vm.runtimeHandle(try vm.callLambda(transform, [.object(value)]))]
            }))
        }
        register("\(single).flatMap(\(function))\(sd)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            let transform = vm.handle(args, 1)
            return .object(vm.allocateForeign(single, NativeRxStream { vm in
                var output: [UInt32] = []
                for value in try stream.producer(vm) {
                    let produced = vm.runtimeHandle(try vm.callLambda(transform, [.object(value)]))
                    if let inner = try? vm.rxStream(produced) {
                        output.append(contentsOf: try inner.producer(vm))
                    }
                }
                return output
            }))
        }
        register("\(single).flatMapObservable(\(function))\(od)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            let transform = vm.handle(args, 1)
            return .object(vm.allocateForeign(observable, NativeRxStream { vm in
                var output: [UInt32] = []
                for value in try stream.producer(vm) {
                    let produced = vm.runtimeHandle(try vm.callLambda(transform, [.object(value)]))
                    if let inner = try? vm.rxStream(produced) {
                        output.append(contentsOf: try inner.producer(vm))
                    }
                }
                return output
            }))
        }
        register("\(single).flatMapCompletable(\(function))\(cd)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            let transform = vm.handle(args, 1)
            return .object(vm.allocateForeign(completer, NativeRxStream { vm in
                for value in try stream.producer(vm) {
                    let produced = vm.runtimeHandle(try vm.callLambda(transform, [.object(value)]))
                    if let inner = try? vm.rxStream(produced) {
                        _ = try inner.producer(vm)
                    }
                }
                return []
            }))
        }
        register("\(single).filter(\(predicate))\(md)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            let predicateHandle = vm.handle(args, 1)
            return .object(vm.allocateForeign(maybe, NativeRxStream { vm in
                guard let value = try stream.producer(vm).first else { return [] }
                let keep = vm.boolOf(vm.runtimeHandle(try vm.callLambda(predicateHandle, [.object(value)])))
                return keep ? [value] : []
            }))
        }
        register("\(single).toObservable()\(od)") { vm, args in
            .object(vm.allocateForeign(observable, try vm.rxStream(args[safe: 0])))
        }
        register("\(single).toFlowable()\(fd)") { vm, args in
            .object(vm.allocateForeign(flowable, try vm.rxStream(args[safe: 0])))
        }
        register("\(single).toMaybe()\(md)") { vm, args in
            .object(vm.allocateForeign(maybe, try vm.rxStream(args[safe: 0])))
        }
        register("\(single).toCompletable()\(cd)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            return .object(vm.allocateForeign(completer, NativeRxStream { vm in
                _ = try stream.producer(vm)
                return []
            }))
        }
        register("\(single).doOnSuccess(\(consumer))\(sd)") { vm, args in
            .object(try sideEffect(args, single, callback: vm.handle(args, 1), onError: false))
        }
        register("\(single).doOnError(\(consumer))\(sd)") { vm, args in
            .object(try sideEffect(args, single, callback: vm.handle(args, 1), onError: true))
        }
        register("\(single).doOnSubscribe(\(consumer))\(sd)") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("\(single).doFinally(\(action))\(sd)") { vm, args in
            .object(try afterTerminal(args, single, callback: vm.handle(args, 1)))
        }
        register("\(single).onErrorReturn(\(function))\(sd)") { vm, args in
            .object(try catching(args, single, fallback: nil, mapper: vm.handle(args, 1), fallbackItem: nil))
        }
        register("\(single).onErrorReturnItem(\(objectD))\(sd)") { vm, args in
            .object(try catching(args, single, fallback: nil, mapper: nil, fallbackItem: vm.handle(args, 1)))
        }
        register("\(single).onErrorResumeNext(\(singleSourceD))\(sd)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            let fallback = try vm.rxStream(args[safe: 1])
            return .object(vm.allocateForeign(single, NativeRxStream { vm in
                do { return try stream.producer(vm) } catch { return try fallback.producer(vm) }
            }))
        }
        register("\(single).onErrorResumeNext(\(function))\(sd)") { vm, args in
            .object(try catching(args, single, fallback: vm.handle(args, 1), mapper: nil, fallbackItem: nil))
        }
        register("\(single).timeout(J\(timeUnit))\(sd)") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("\(single).retry()\(sd)") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("\(single).cache()\(sd)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            var cached: [UInt32]?
            return .object(vm.allocateForeign(single, NativeRxStream { vm in
                if let cached { return cached }
                let values = try stream.producer(vm)
                cached = values
                return values
            }))
        }
        register("\(single).subscribe(\(consumer))\(disposableD)") { vm, args in
            .object(try vm.rxSubscribe(
                args[safe: 0],
                onNext: vm.handle(args, 1),
                onError: 0,
                onComplete: 0,
                disposableClass: disposable
            ))
        }
        register("\(single).subscribe(\(consumer)\(consumer))\(disposableD)") { vm, args in
            .object(try vm.rxSubscribe(
                args[safe: 0],
                onNext: vm.handle(args, 1),
                onError: vm.handle(args, 2),
                onComplete: 0,
                disposableClass: disposable
            ))
        }
        register("\(single).subscribe()\(disposableD)") { vm, args in
            .object(try vm.rxSubscribe(
                args[safe: 0],
                onNext: 0,
                onError: 0,
                onComplete: 0,
                disposableClass: disposable
            ))
        }
        register("\(single).blockingGet()\(objectD)") { vm, args in
            guard let first = try vm.rxStream(args[safe: 0]).producer(vm).first else {
                throw InterpreterError.javaException("NoSuchElementException: Sequence contains no elements")
            }
            return .object(first)
        }
        register("\(single).blockingSubscribe()V") { vm, args in
            _ = try vm.rxStream(args[safe: 0]).producer(vm)
            return .void
        }
        register("\(single).blockingSubscribe(\(consumer))V") { vm, args in
            let callback = vm.handle(args, 1)
            for value in try vm.rxStream(args[safe: 0]).producer(vm) {
                _ = try vm.callLambda(callback, [.object(value)])
            }
            return .void
        }

        // MARK: Completable

        register("\(completer).fromAction(\(action))\(cd)") { vm, args in
            let callback = vm.handle(args, 0)
            return .object(vm.allocateForeign(completer, NativeRxStream { vm in
                if callback != 0 { _ = try vm.callLambda(callback, []) }
                return []
            }))
        }
        register("\(completer).fromRunnable(\(runnable))\(cd)") { vm, args in
            let callback = vm.handle(args, 0)
            return .object(vm.allocateForeign(completer, NativeRxStream { vm in
                if callback != 0 { _ = try vm.callLambda(callback, []) }
                return []
            }))
        }
        register("\(completer).complete()\(cd)") { vm, _ in
            .object(vm.allocateForeign(completer, NativeRxStream { _ in [] }))
        }
        register("\(completer).error(\(throwable))\(cd)") { vm, args in
            let failure = vm.rxError(from: vm.handle(args, 0))
            return .object(vm.allocateForeign(completer, NativeRxStream { _ in throw failure }))
        }
        register("\(completer).andThen(\(observableSourceD))\(od)") { vm, args in
            let first = try vm.rxStream(args[safe: 0])
            let second = try vm.rxStream(args[safe: 1])
            return .object(vm.allocateForeign(observable, NativeRxStream { vm in
                _ = try first.producer(vm)
                return try second.producer(vm)
            }))
        }
        register("\(completer).andThen(\(singleSourceD))\(sd)") { vm, args in
            let first = try vm.rxStream(args[safe: 0])
            let second = try vm.rxStream(args[safe: 1])
            return .object(vm.allocateForeign(single, NativeRxStream { vm in
                _ = try first.producer(vm)
                return try second.producer(vm)
            }))
        }
        register("\(completer).doOnComplete(\(action))\(cd)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            let callback = vm.handle(args, 1)
            return .object(vm.allocateForeign(completer, NativeRxStream { vm in
                _ = try stream.producer(vm)
                if callback != 0 { _ = try vm.callLambda(callback, []) }
                return []
            }))
        }
        register("\(completer).doOnError(\(consumer))\(cd)") { vm, args in
            .object(try sideEffect(args, completer, callback: vm.handle(args, 1), onError: true))
        }
        register("\(completer).doFinally(\(action))\(cd)") { vm, args in
            .object(try afterTerminal(args, completer, callback: vm.handle(args, 1)))
        }
        register("\(completer).toObservable()\(od)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            return .object(vm.allocateForeign(observable, NativeRxStream { vm in
                _ = try stream.producer(vm)
                return []
            }))
        }
        register("\(completer).toSingleDefault(\(objectD))\(sd)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            let value = vm.handle(args, 1)
            return .object(vm.allocateForeign(single, NativeRxStream { vm in
                _ = try stream.producer(vm)
                return [value]
            }))
        }
        register("\(completer).subscribe()\(disposableD)") { vm, args in
            .object(try vm.rxSubscribe(
                args[safe: 0],
                onNext: 0,
                onError: 0,
                onComplete: 0,
                disposableClass: disposable
            ))
        }
        register("\(completer).subscribe(\(action))\(disposableD)") { vm, args in
            .object(try vm.rxSubscribe(
                args[safe: 0],
                onNext: 0,
                onError: 0,
                onComplete: vm.handle(args, 1),
                disposableClass: disposable
            ))
        }
        register("\(completer).subscribe(\(action)\(consumer))\(disposableD)") { vm, args in
            .object(try vm.rxSubscribe(
                args[safe: 0],
                onNext: 0,
                onError: vm.handle(args, 2),
                onComplete: vm.handle(args, 1),
                disposableClass: disposable
            ))
        }
        register("\(completer).blockingAwait()V") { vm, args in
            _ = try vm.rxStream(args[safe: 0]).producer(vm)
            return .void
        }
        register("\(completer).blockingGet()V") { vm, args in
            _ = try vm.rxStream(args[safe: 0]).producer(vm)
            return .void
        }

        // MARK: Maybe

        register("\(maybe).fromCallable(\(callable))\(md)") { vm, args in
            let source = vm.handle(args, 0)
            return .object(vm.allocateForeign(maybe, NativeRxStream { vm in
                let value = vm.runtimeHandle(try vm.callLambda(source, []))
                return value == 0 ? [] : [value]
            }))
        }
        register("\(maybe).just(\(objectD))\(md)") { vm, args in
            let value = vm.handle(args, 0)
            return .object(vm.allocateForeign(maybe, NativeRxStream { _ in [value] }))
        }
        register("\(maybe).empty()\(md)") { vm, _ in
            .object(vm.allocateForeign(maybe, NativeRxStream { _ in [] }))
        }
        register("\(maybe).error(\(throwable))\(md)") { vm, args in
            let failure = vm.rxError(from: vm.handle(args, 0))
            return .object(vm.allocateForeign(maybe, NativeRxStream { _ in throw failure }))
        }
        register("\(maybe).fromAction(\(action))\(md)") { vm, args in
            let callback = vm.handle(args, 0)
            return .object(vm.allocateForeign(maybe, NativeRxStream { vm in
                if callback != 0 { _ = try vm.callLambda(callback, []) }
                return []
            }))
        }
        register("\(maybe).map(\(function))\(md)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            let transform = vm.handle(args, 1)
            return .object(vm.allocateForeign(maybe, NativeRxStream { vm in
                guard let value = try stream.producer(vm).first else { return [] }
                return [vm.runtimeHandle(try vm.callLambda(transform, [.object(value)]))]
            }))
        }
        register("\(maybe).flatMapSingle(\(function))\(sd)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            let transform = vm.handle(args, 1)
            return .object(vm.allocateForeign(single, NativeRxStream { vm in
                guard let value = try stream.producer(vm).first else { return [] }
                let produced = vm.runtimeHandle(try vm.callLambda(transform, [.object(value)]))
                return try vm.rxStream(produced).producer(vm)
            }))
        }
        register("\(maybe).flatMap(\(function))\(md)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            let transform = vm.handle(args, 1)
            return .object(vm.allocateForeign(maybe, NativeRxStream { vm in
                var output: [UInt32] = []
                for value in try stream.producer(vm) {
                    let produced = vm.runtimeHandle(try vm.callLambda(transform, [.object(value)]))
                    if let inner = try? vm.rxStream(produced) {
                        output.append(contentsOf: try inner.producer(vm))
                    }
                }
                return output
            }))
        }
        register("\(maybe).filter(\(predicate))\(md)") { vm, args in
            .object(try filterStream(args, maybe, keep: true))
        }
        register("\(maybe).defaultIfEmpty(\(objectD))\(md)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            let fallback = vm.handle(args, 1)
            return .object(vm.allocateForeign(maybe, NativeRxStream { vm in
                let values = try stream.producer(vm)
                return values.isEmpty ? [fallback] : values
            }))
        }
        register("\(maybe).toSingle()\(sd)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            return .object(vm.allocateForeign(single, NativeRxStream { vm in
                let values = try stream.producer(vm)
                guard !values.isEmpty else {
                    throw InterpreterError.javaException("NoSuchElementException: Sequence contains no elements")
                }
                return values
            }))
        }
        register("\(maybe).toSingle(\(objectD))\(sd)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            let fallback = vm.handle(args, 1)
            return .object(vm.allocateForeign(single, NativeRxStream { vm in
                let values = try stream.producer(vm)
                return [values.first ?? fallback]
            }))
        }
        register("\(maybe).toObservable()\(od)") { vm, args in
            .object(vm.allocateForeign(observable, try vm.rxStream(args[safe: 0])))
        }
        register("\(maybe).toCompletable()\(cd)") { vm, args in
            let stream = try vm.rxStream(args[safe: 0])
            return .object(vm.allocateForeign(completer, NativeRxStream { vm in
                _ = try stream.producer(vm)
                return []
            }))
        }
        register("\(maybe).doOnSuccess(\(consumer))\(md)") { vm, args in
            .object(try sideEffect(args, maybe, callback: vm.handle(args, 1), onError: false))
        }
        register("\(maybe).doOnError(\(consumer))\(md)") { vm, args in
            .object(try sideEffect(args, maybe, callback: vm.handle(args, 1), onError: true))
        }
        register("\(maybe).doOnComplete(\(action))\(md)") { vm, args in
            .object(try sideEffect(args, maybe, callback: vm.handle(args, 1), onError: false))
        }
        register("\(maybe).doFinally(\(action))\(md)") { vm, args in
            .object(try afterTerminal(args, maybe, callback: vm.handle(args, 1)))
        }
        register("\(maybe).onErrorReturnItem(\(objectD))\(md)") { vm, args in
            .object(try catching(args, maybe, fallback: nil, mapper: nil, fallbackItem: vm.handle(args, 1)))
        }
        register("\(maybe).subscribe(\(consumer))\(disposableD)") { vm, args in
            .object(try vm.rxSubscribe(
                args[safe: 0],
                onNext: vm.handle(args, 1),
                onError: 0,
                onComplete: 0,
                disposableClass: disposable
            ))
        }
        register("\(maybe).subscribe(\(consumer)\(consumer))\(disposableD)") { vm, args in
            .object(try vm.rxSubscribe(
                args[safe: 0],
                onNext: vm.handle(args, 1),
                onError: vm.handle(args, 2),
                onComplete: 0,
                disposableClass: disposable
            ))
        }
        register("\(maybe).subscribe(\(consumer)\(consumer)\(action))\(disposableD)") { vm, args in
            .object(try vm.rxSubscribe(
                args[safe: 0],
                onNext: vm.handle(args, 1),
                onError: vm.handle(args, 2),
                onComplete: vm.handle(args, 3),
                disposableClass: disposable
            ))
        }
        register("\(maybe).subscribe()\(disposableD)") { vm, args in
            .object(try vm.rxSubscribe(
                args[safe: 0],
                onNext: 0,
                onError: 0,
                onComplete: 0,
                disposableClass: disposable
            ))
        }
        register("\(maybe).blockingGet()\(objectD)") { vm, args in
            .object(try vm.rxStream(args[safe: 0]).producer(vm).first ?? 0)
        }

        // MARK: Emitters

        for emitterName in ["ObservableEmitter", "FlowableEmitter"] {
            let owner = "\(flavor.core).\(emitterName)"
            register("\(owner).onNext(\(objectD))V") { vm, args in
                if let emitter = vm.payload(at: vm.handle(args, 0), as: NativeRxEmitter.self) {
                    emitter.values.append(vm.handle(args, 1))
                }
                return .void
            }
            register("\(owner).onError(\(throwable))V") { vm, args in
                if let emitter = vm.payload(at: vm.handle(args, 0), as: NativeRxEmitter.self) {
                    let error = vm.rxError(from: vm.handle(args, 1))
                    emitter.failure = "\(error.thrownType): \(error.thrownMessage)"
                }
                return .void
            }
            register("\(owner).onComplete()V") { vm, args in
                if let emitter = vm.payload(at: vm.handle(args, 0), as: NativeRxEmitter.self) {
                    emitter.completed = true
                }
                return .void
            }
            register("\(owner).isDisposed()Z") { vm, args in
                .int(vm.payload(at: vm.handle(args, 0), as: NativeRxEmitter.self)?.disposed == true ? 1 : 0)
            }
            register("\(owner).setCancellable(\(descriptor("\(flavor.functions).Cancellable")))V") { vm, args in
                let cancellable = vm.handle(args, 1)
                _ = cancellable
                if let emitter = vm.payload(at: vm.handle(args, 0), as: NativeRxEmitter.self) {
                    emitter.disposed = false
                }
                return .void
            }
            register("\(owner).serialize()\(descriptor(owner))") { vm, args in
                .object(vm.handle(args, 0))
            }
        }
        for emitterName in ["SingleEmitter", "MaybeEmitter"] {
            let owner = "\(flavor.core).\(emitterName)"
            register("\(owner).onSuccess(\(objectD))V") { vm, args in
                if let emitter = vm.payload(at: vm.handle(args, 0), as: NativeRxEmitter.self) {
                    emitter.values.append(vm.handle(args, 1))
                    emitter.completed = true
                }
                return .void
            }
            register("\(owner).onError(\(throwable))V") { vm, args in
                if let emitter = vm.payload(at: vm.handle(args, 0), as: NativeRxEmitter.self) {
                    let error = vm.rxError(from: vm.handle(args, 1))
                    emitter.failure = "\(error.thrownType): \(error.thrownMessage)"
                }
                return .void
            }
            register("\(owner).isDisposed()Z") { vm, args in
                .int(vm.payload(at: vm.handle(args, 0), as: NativeRxEmitter.self)?.disposed == true ? 1 : 0)
            }
        }
        let maybeEmitter = "\(flavor.core).MaybeEmitter"
        register("\(maybeEmitter).onComplete()V") { vm, args in
            if let emitter = vm.payload(at: vm.handle(args, 0), as: NativeRxEmitter.self) {
                emitter.completed = true
            }
            return .void
        }
        let completableEmitter = "\(flavor.core).CompletableEmitter"
        register("\(completableEmitter).onComplete()V") { vm, args in
            if let emitter = vm.payload(at: vm.handle(args, 0), as: NativeRxEmitter.self) {
                emitter.completed = true
            }
            return .void
        }
        register("\(completableEmitter).onError(\(throwable))V") { vm, args in
            if let emitter = vm.payload(at: vm.handle(args, 0), as: NativeRxEmitter.self) {
                let error = vm.rxError(from: vm.handle(args, 1))
                emitter.failure = "\(error.thrownType): \(error.thrownMessage)"
            }
            return .void
        }

        // MARK: Schedulers

        for name in ["io", "computation", "single", "newThread", "trampoline"] {
            register("\(schedulers).\(name)()\(schedulerD)") { vm, _ in
                .object(vm.allocateForeign(scheduler, NativeRxScheduler(name)))
            }
        }
        register("\(schedulers).from(\(descriptor("java.util.concurrent.Executor")))\(schedulerD)") { vm, _ in
            .object(vm.allocateForeign(scheduler, NativeRxScheduler("executor")))
        }
        register("\(androidSchedulers).mainThread()\(schedulerD)") { vm, _ in
            .object(vm.allocateForeign(scheduler, NativeRxScheduler("main")))
        }
        register("\(androidSchedulers).from(\(schedulerD))\(schedulerD)") { vm, args in
            .object(vm.handle(args, 0))
        }

        // MARK: Disposables

        register("\(disposable).dispose()V") { vm, args in
            if let state = vm.payload(at: vm.handle(args, 0), as: NativeRxDisposable.self) {
                state.disposed = true
                if state.onDispose != 0 {
                    _ = try? vm.callLambda(state.onDispose, [])
                }
            }
            if let composite = vm.payload(at: vm.handle(args, 0), as: NativeRxComposite.self) {
                vm.disposeComposite(composite)
            }
            return .void
        }
        register("\(disposable).isDisposed()Z") { vm, args in
            if let state = vm.payload(at: vm.handle(args, 0), as: NativeRxDisposable.self) {
                return .int(state.disposed ? 1 : 0)
            }
            if let composite = vm.payload(at: vm.handle(args, 0), as: NativeRxComposite.self) {
                return .int(composite.disposed ? 1 : 0)
            }
            return .int(0)
        }
        register("\(composite).<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("CompositeDisposable.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeRxComposite()
            return .void
        }
        register("\(composite).add(\(disposableD))V") { vm, args in
            if let composite = vm.payload(at: vm.handle(args, 0), as: NativeRxComposite.self) {
                composite.disposables.append(vm.handle(args, 1))
            }
            return .void
        }
        register("\(composite).addAll(\(disposableD))V") { vm, args in
            if let composite = vm.payload(at: vm.handle(args, 0), as: NativeRxComposite.self) {
                composite.disposables.append(vm.handle(args, 1))
            }
            return .void
        }
        register("\(composite).remove(\(disposableD))Z") { vm, args in
            guard let composite = vm.payload(at: vm.handle(args, 0), as: NativeRxComposite.self) else { return .int(0) }
            let target = vm.handle(args, 1)
            let before = composite.disposables.count
            composite.disposables.removeAll { $0 == target }
            return .int(before != composite.disposables.count ? 1 : 0)
        }
        register("\(composite).delete(\(disposableD))Z") { vm, args in
            guard let composite = vm.payload(at: vm.handle(args, 0), as: NativeRxComposite.self) else { return .int(0) }
            let target = vm.handle(args, 1)
            let before = composite.disposables.count
            composite.disposables.removeAll { $0 == target }
            return .int(before != composite.disposables.count ? 1 : 0)
        }
        register("\(composite).clear()V") { vm, args in
            if let composite = vm.payload(at: vm.handle(args, 0), as: NativeRxComposite.self) {
                for item in composite.disposables {
                    if let state = vm.payload(at: item, as: NativeRxDisposable.self), !state.disposed {
                        state.disposed = true
                        if state.onDispose != 0 { _ = try? vm.callLambda(state.onDispose, []) }
                    } else if let nested = vm.payload(at: item, as: NativeRxComposite.self) {
                        vm.disposeComposite(nested)
                    }
                }
                composite.disposables.removeAll()
            }
            return .void
        }
        register("\(composite).dispose()V") { vm, args in
            if let composite = vm.payload(at: vm.handle(args, 0), as: NativeRxComposite.self) {
                vm.disposeComposite(composite)
            }
            return .void
        }
        register("\(composite).isDisposed()Z") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeRxComposite.self)?.disposed == true ? 1 : 0)
        }
        register("\(composite).size()I") { vm, args in
            .int(Int32(vm.payload(at: vm.handle(args, 0), as: NativeRxComposite.self)?.disposables.count ?? 0))
        }
        register("\(disposables).empty()\(disposableD)") { vm, _ in
            .object(vm.allocateForeign(disposable, NativeRxDisposable()))
        }
        register("\(disposables).disposed()\(disposableD)") { vm, _ in
            let state = NativeRxDisposable()
            state.disposed = true
            return .object(vm.allocateForeign(disposable, state))
        }
        register("\(disposables).create()\(disposableD)") { vm, _ in
            .object(vm.allocateForeign(disposable, NativeRxDisposable()))
        }
        register("\(disposables).create(\(action))\(disposableD)") { vm, args in
            let state = NativeRxDisposable()
            state.onDispose = vm.handle(args, 0)
            return .object(vm.allocateForeign(disposable, state))
        }
        register("\(disposables).fromAction(\(action))\(disposableD)") { vm, args in
            let state = NativeRxDisposable()
            state.onDispose = vm.handle(args, 0)
            return .object(vm.allocateForeign(disposable, state))
        }
        register("\(disposables).fromRunnable(\(runnable))\(disposableD)") { vm, args in
            let state = NativeRxDisposable()
            state.onDispose = vm.handle(args, 0)
            return .object(vm.allocateForeign(disposable, state))
        }

        // MARK: Subjects

        for subjectName in [
            "BehaviorSubject", "PublishSubject", "ReplaySubject", "AsyncSubject",
            "Subject", "SingleSubject", "CompletableSubject", "MaybeSubject",
        ] {
            let owner = "\(flavor.subjects).\(subjectName)"
            let ownerD = descriptor(owner)
            let behavior = subjectName == "BehaviorSubject"
            Self.librarySupertypes[owner] = [observable]
            register("\(owner).create()\(ownerD)") { vm, _ in
                .object(vm.allocateForeign(owner, NativeRxSubject(behavior: behavior)))
            }
            register("\(owner).onNext(\(objectD))V") { vm, args in
                if let subject = vm.payload(at: vm.handle(args, 0), as: NativeRxSubject.self) {
                    subject.state.values.append(vm.handle(args, 1))
                    subject.state.latest = vm.handle(args, 1)
                    subject.state.hasLatest = true
                }
                return .void
            }
            register("\(owner).onError(\(throwable))V") { vm, args in
                if let subject = vm.payload(at: vm.handle(args, 0), as: NativeRxSubject.self) {
                    let error = vm.rxError(from: vm.handle(args, 1))
                    subject.state.failure = "\(error.thrownType): \(error.thrownMessage)"
                    subject.state.completed = true
                }
                return .void
            }
            register("\(owner).onComplete()V") { vm, args in
                if let subject = vm.payload(at: vm.handle(args, 0), as: NativeRxSubject.self) {
                    subject.state.completed = true
                }
                return .void
            }
            register("\(owner).hasValue()Z") { vm, args in
                .int(vm.payload(at: vm.handle(args, 0), as: NativeRxSubject.self)?.state.hasLatest == true ? 1 : 0)
            }
            register("\(owner).getValue()\(objectD)") { vm, args in
                guard let state = vm.payload(at: vm.handle(args, 0), as: NativeRxSubject.self)?.state,
                      state.hasLatest
                else {
                    throw InterpreterError.javaException("NoSuchElementException: No value")
                }
                return .object(state.latest)
            }
            register("\(owner).hasComplete()Z") { vm, args in
                .int(vm.payload(at: vm.handle(args, 0), as: NativeRxSubject.self)?.state.completed == true ? 1 : 0)
            }
            register("\(owner).hasThrowable()Z") { vm, args in
                .int(vm.payload(at: vm.handle(args, 0), as: NativeRxSubject.self)?.state.failure != nil ? 1 : 0)
            }
            register("\(owner).onNext(\(objectD)\(objectD))V") { vm, args in
                if let subject = vm.payload(at: vm.handle(args, 0), as: NativeRxSubject.self) {
                    subject.state.values.append(vm.handle(args, 2))
                    subject.state.latest = vm.handle(args, 2)
                    subject.state.hasLatest = true
                }
                return .void
            }
            _ = ownerD
        }

        // Behaviors specific to BehaviorSubject
        let behaviorSubject = "\(flavor.subjects).BehaviorSubject"
        let behaviorD = descriptor(behaviorSubject)
        Self.librarySupertypes[behaviorSubject] = [observable]
        register("\(behaviorSubject).createDefault(\(objectD))\(behaviorD)") { vm, args in
            let subject = NativeRxSubject(behavior: true)
            subject.state.latest = vm.handle(args, 0)
            subject.state.hasLatest = true
            return .object(vm.allocateForeign(behaviorSubject, subject))
        }
        register("\(behaviorSubject).getValue()\(objectD)") { vm, args in
            guard let state = vm.payload(at: vm.handle(args, 0), as: NativeRxSubject.self)?.state,
                  state.hasLatest
            else {
                throw InterpreterError.javaException("NoSuchElementException: No value")
            }
            return .object(state.latest)
        }

        // A subject answers the Observable calls it is used with.
        for owner in [
            "\(flavor.subjects).BehaviorSubject",
            "\(flavor.subjects).PublishSubject",
            "\(flavor.subjects).ReplaySubject",
            "\(flavor.subjects).AsyncSubject",
            "\(flavor.subjects).Subject",
        ] {
            let ownerD = descriptor(owner)
            register("\(owner).subscribe(\(consumer))\(disposableD)") { vm, args in
                .object(try vm.rxSubscribe(
                    args[safe: 0],
                    onNext: vm.handle(args, 1),
                    onError: 0,
                    onComplete: 0,
                    disposableClass: disposable
                ))
            }
            register("\(owner).subscribe(\(consumer)\(consumer))\(disposableD)") { vm, args in
                .object(try vm.rxSubscribe(
                    args[safe: 0],
                    onNext: vm.handle(args, 1),
                    onError: vm.handle(args, 2),
                    onComplete: 0,
                    disposableClass: disposable
                ))
            }
            register("\(owner).subscribe(\(consumer)\(consumer)\(action))\(disposableD)") { vm, args in
                .object(try vm.rxSubscribe(
                    args[safe: 0],
                    onNext: vm.handle(args, 1),
                    onError: vm.handle(args, 2),
                    onComplete: vm.handle(args, 3),
                    disposableClass: disposable
                ))
            }
            register("\(owner).subscribe()\(disposableD)") { vm, args in
                .object(try vm.rxSubscribe(
                    args[safe: 0],
                    onNext: 0,
                    onError: 0,
                    onComplete: 0,
                    disposableClass: disposable
                ))
            }
            register("\(owner).map(\(function))\(ownerD)") { vm, args in
                .object(try mapStream(args, owner, "map"))
            }
            register("\(owner).filter(\(predicate))\(ownerD)") { vm, args in
                .object(try filterStream(args, owner, keep: true))
            }
        }
    }

    func disposeComposite(_ composite: NativeRxComposite) {
        guard !composite.disposed else { return }
        composite.disposed = true
        for item in composite.disposables {
            if let state = payload(at: item, as: NativeRxDisposable.self), !state.disposed {
                state.disposed = true
                if state.onDispose != 0 { _ = try? callLambda(state.onDispose, []) }
            } else if let nested = payload(at: item, as: NativeRxComposite.self) {
                disposeComposite(nested)
            }
        }
    }

    func subscribeObserver(
        _ streamLike: UInt32,
        observer: UInt32,
        disposableClass: String,
        disposableD: String
    ) throws -> UInt32 {
        let stream = try rxStream(streamLike)
        let disposableHandle = allocateForeign(disposableClass, NativeRxDisposable())
        if responds(to: "onSubscribe", descriptor: "(\(disposableD))V", on: observer) {
            _ = try call(method: "onSubscribe", descriptor: "(\(disposableD))V", on: observer, arguments: [.object(disposableHandle)])
        }
        do {
            let values = try stream.producer(self)
            for value in values {
                _ = try callLambda(observer, [.object(value)])
            }
            if stream.completes, responds(to: "onComplete", descriptor: "()V", on: observer) {
                _ = try call(method: "onComplete", descriptor: "()V", on: observer)
            }
        } catch {
            if responds(to: "onError", descriptor: "(Ljava/lang/Throwable;)V", on: observer) {
                _ = try call(
                    method: "onError",
                    descriptor: "(Ljava/lang/Throwable;)V",
                    on: observer,
                    arguments: [.object(rxThrowable(for: error))]
                )
            } else {
                throw error
            }
        }
        return disposableHandle
    }
}



private extension Array where Element == UInt32 {
    /// The argument at a position, or 0 when a call hands fewer values than its signature says.
    subscript(safe index: Int) -> UInt32 {
        indices.contains(index) ? self[index] : 0
    }
}
