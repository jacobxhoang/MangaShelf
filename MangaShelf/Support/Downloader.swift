//
//  Downloader.swift
//  MangaShelf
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

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        return URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
    }()

    func download(
        _ url: URL,
        progress: @escaping (Double) -> Void,
        completion: @escaping (Result<Data, Error>) -> Void
    ) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60

        let task = session.downloadTask(with: request)
        handlers[task.taskIdentifier] = Handler(progress: progress, completion: completion)
        task.resume()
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
        guard let handler = handlers[downloadTask.taskIdentifier], totalBytesExpectedToWrite > 0 else {
            return
        }

        handler.progress(min(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 1))
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let handler = handlers.removeValue(forKey: downloadTask.taskIdentifier) else { return }

        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            handler.completion(.failure(RepositoryError.badResponse(http.statusCode)))
            return
        }

        do {
            let data = try Data(contentsOf: location)
            handler.progress(1)
            handler.completion(.success(data))
        } catch {
            handler.completion(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let handler = handlers.removeValue(forKey: task.taskIdentifier) else { return }
        handler.completion(.failure(error))
    }
}
