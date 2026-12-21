//
//  DemoSource.swift
//  MangaShelf
//
//  Twelve sample titles whose pages are drawn on device, so the reader and the
//  library work offline and with no server.
//

import Foundation

struct DemoSource: MangaSource {
    let id = "demo"
    let name = "Sample shelf"
    let summary = "Twelve sample titles with pages drawn on device. Works offline."
    let symbol = "sparkles"

    func popular() async throws -> [Manga] {
        Self.allMangas
    }

    func search(_ query: String) async throws -> [Manga] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Self.allMangas }
        return Self.allMangas.filter { manga in
            manga.title.localizedCaseInsensitiveContains(trimmed)
                || manga.author.localizedCaseInsensitiveContains(trimmed)
                || manga.genres.contains { $0.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    func chapters(for manga: Manga) async throws -> [Chapter] {
        let seed = Self.stableSeed(manga.url)
        let count = 8 + seed % 7
        let now = Date()

        return (1...count).map { number in
            Chapter(
                mangaID: manga.id,
                url: "chapter-\(number)",
                name: "Chapter \(number) · \(Self.subtitles[(seed &+ number) % Self.subtitles.count])",
                number: Double(number),
                dateUpload: now.addingTimeInterval(-Double(count - number) * 604_800)
            )
        }
    }

    func pages(for chapter: Chapter, in manga: Manga) async throws -> [PageRef] {
        let seed = Self.stableSeed(chapter.id)
        let count = 9 + seed % 5

        return (0..<count).map { index in
            PageRef(
                id: "\(chapter.id)#\(index)",
                index: index,
                kind: .generated(seed: seed &+ index &* 7_919)
            )
        }
    }

    // MARK: - Content

    private struct DemoEntry {
        let title: String
        let author: String
        let summary: String
        let genres: [String]
        let status: Manga.Status
    }

    private static let entries: [DemoEntry] = [
        DemoEntry(
            title: "Ashfall Requiem",
            author: "R. Okonjo",
            summary: "A cathedral city survives under a sky of falling ash. Its last bell-ringer keeps a promise to a friend who never came back, and the dead keep sending letters.",
            genres: ["Dark fantasy", "Drama"],
            status: .ongoing
        ),
        DemoEntry(
            title: "Orbital Drift",
            author: "M. Halden",
            summary: "Two salvage pilots share a ship too small for their history. When a derelict answers a call nobody made, the long silence between them starts to crack.",
            genres: ["Sci-fi", "Mystery"],
            status: .ongoing
        ),
        DemoEntry(
            title: "The Teahouse at World's End",
            author: "S. Aoyama",
            summary: "A teahouse sits on the last road out of the world. Travelers stop for one cup, and the keeper learns why each of them is leaving.",
            genres: ["Slice of life", "Supernatural"],
            status: .completed
        ),
        DemoEntry(
            title: "Kaiju Season",
            author: "T. Verhoeven",
            summary: "Every autumn the coast floods with something enormous and patient. A town of ferrymen, welders and teenagers has learned to live beside it — until this year, when it learns their names.",
            genres: ["Action", "Sci-fi"],
            status: .ongoing
        ),
        DemoEntry(
            title: "Ink & Iron",
            author: "L. Baptiste",
            summary: "A printmaker and a blacksmith make a banned book in a city that burns them. Typesetting is slow, the presses are louder than they should be, and the guard is getting clever.",
            genres: ["Historical", "Thriller"],
            status: .completed
        ),
        DemoEntry(
            title: "Neon Sakura",
            author: "H. Mizuki",
            summary: "In a ward where the cherry trees are synthetic and bloom on a timer, a courier who delivers memories for a living is asked to lose one.",
            genres: ["Cyberpunk", "Romance"],
            status: .ongoing
        ),
        DemoEntry(
            title: "Paper Suns",
            author: "A. Delacroix",
            summary: "Two students fold suns out of exam paper, one for every day they are not allowed to see each other. The pile becomes a small, bright, unmanageable country.",
            genres: ["Romance", "School life"],
            status: .completed
        ),
        DemoEntry(
            title: "The Cartographer's Daughter",
            author: "E. Nkemelu",
            summary: "Her father mapped every coast that mattered. She maps the ones that move, and the sea takes offense.",
            genres: ["Adventure", "Fantasy"],
            status: .ongoing
        ),
        DemoEntry(
            title: "Silent Bells",
            author: "K. Ferreira",
            summary: "A village where bells ring only for the missing. The new schoolteacher hears one at midnight and no one will tell her whose name it carries.",
            genres: ["Mystery", "Horror"],
            status: .hiatus
        ),
        DemoEntry(
            title: "Hollow Bloom",
            author: "N. Saito",
            summary: "A gardener grows flowers that remember the people who planted them. A customer asks for a bouquet of someone who is still alive, and the roots begin to listen.",
            genres: ["Horror", "Drama"],
            status: .ongoing
        ),
        DemoEntry(
            title: "Starfall Kitchen",
            author: "P. Okafor",
            summary: "A diner near a meteor shower serves whatever falls. The menu changes nightly, the regulars are impossible, and the health inspector is due.",
            genres: ["Comedy", "Slice of life"],
            status: .completed
        ),
        DemoEntry(
            title: "Rust Garden",
            author: "V. Ivanova",
            summary: "Three generations keep a greenhouse inside a dead factory. The plants are thriving. The machines are starting to ask about it.",
            genres: ["Drama", "Sci-fi"],
            status: .unknown
        ),
    ]

    private static let subtitles = [
        "The Long Road",
        "Quiet Hours",
        "What the Water Said",
        "Small Mercies",
        "A Door Left Open",
        "The Weight of It",
        "Night Shift",
        "First Frost",
        "The Answer",
        "Held Breath",
        "Two Kinds of Silence",
        "After the Rain",
    ]

    static let allMangas: [Manga] = entries.enumerated().map { index, entry in
        Manga(
            sourceID: "demo",
            url: "demo-\(index + 1)",
            title: entry.title,
            author: entry.author,
            artist: entry.author,
            summary: entry.summary,
            genres: entry.genres,
            status: entry.status,
            coverSeed: index * 137 + 29
        )
    }

    static func stableSeed(_ string: String) -> Int {
        var hash = 7
        for scalar in string.unicodeScalars {
            hash = (hash &* 31 &+ Int(scalar.value)) & 0x7fff_ffff
        }
        return hash
    }
}
