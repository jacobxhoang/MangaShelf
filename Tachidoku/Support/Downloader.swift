//
//  Downloader.swift
//  Yomu
//
//  One download at a time is not a limitation here: this reports progress for
//  whichever downloads are running, keyed by task.
//

import Foundation

final class Downloader: NSObject {
    static let shared = Downloader()

    private struct Handler {
        let progress: (Double) -> Void
        let completion: (Result<Data, Error>) -> Void
    }

    private var handlers: [Int: Handler] = [:]
    private let lock = NSLock()
    private let delegateQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        return queue
    }()

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        return URLSession(configuration: configuration, delegate: self, delegateQueue: delegateQueue)
    }()

    func download(
        _ url: URL,
        progress: @escaping (Double) -> Void,
        completion: @escaping (Result<Data, Error>) -> Void
    ) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60

        let task = session.downloadTask(with: request)
        lock.lock()
        handlers[task.taskIdentifier] = Handler(progress: progress, completion: completion)
        lock.unlock()
        task.resume()
    }

    private func handler(for id: Int) -> Handler? {
        lock.lock()
        defer { lock.unlock() }
        return handlers[id]
    }

    private func removeHandler(for id: Int) -> Handler? {
        lock.lock()
        defer { lock.unlock() }
        return handlers.removeValue(forKey: id)
    }
}

extension Downloader: URLSessionDownloadDelegate {
    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0,
              let handler = handler(for: downloadTask.taskIdentifier) else { return }
        let value = min(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 1)
        DispatchQueue.main.async { handler.progress(value) }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let handler = removeHandler(for: downloadTask.taskIdentifier) else { return }

        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            DispatchQueue.main.async {
                handler.completion(.failure(RepositoryError.badResponse(http.statusCode)))
            }
            return
        }

        do {
            // The package is read off the main thread; only the finished data comes back to it.
            let data = try Data(contentsOf: location)
            DispatchQueue.main.async {
                handler.progress(1)
                handler.completion(.success(data))
            }
        } catch {
            DispatchQueue.main.async { handler.completion(.failure(error)) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let handler = removeHandler(for: task.taskIdentifier) else { return }
        DispatchQueue.main.async { handler.completion(.failure(error)) }
    }
}
