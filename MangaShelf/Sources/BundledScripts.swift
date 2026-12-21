//
//  BundledScripts.swift
//  MangaShelf
//
//  A source that ships with the app and runs with no network and no server, so
//  the on-device runtime always has something to show.
//

import Foundation

enum BundledScripts {
    static let example = #"""
    // Example on-device source.
    //
    // A source is one JavaScript object with up to five functions. Everything
    // runs inside the app: fetchText() and fetchJSON() reach the network, and
    // parse(html) turns a page into a tree with select() on it.
    //
    // Returning page URLs that start with "demo:" asks the app to draw that
    // page itself, which is how this example works with no network at all.

    const __exampleTitles = [
      {
        slug: 'lighthouse',
        title: 'The Lighthouse Keeper Logs',
        author: 'A. Voss',
        description: 'A keeper on a rock with one lamp and a radio that only receives. Every entry in the log is dated, and one of them is dated tomorrow.',
        genres: ['Mystery', 'Slice of life'],
        chapters: ['Low Tide', 'The Lamp Room', 'A Boat Without Lights', 'Last Entry']
      },
      {
        slug: 'paper-moon',
        title: 'Paper Moon Courier',
        author: 'K. Sera',
        description: 'Letters are folded into birds and flown across a city that has run out of stamps. A courier who never reads the mail gets one addressed to her.',
        genres: ['Fantasy', 'Romance'],
        chapters: ['First Class', 'Return to Sender', 'Poste Restante']
      },
      {
        slug: 'signal-garden',
        title: 'Signal Garden',
        author: 'H. Oyelaran',
        description: 'Somebody planted antennae in a greenhouse and now the tomatoes broadcast on shortwave. The botanist listens, and starts writing back.',
        genres: ['Sci-fi', 'Comedy'],
        chapters: ['Germination', 'Frequency', 'Harvest Static', 'Replanting', 'Sign Off']
      }
    ];

    const source = {
      id: 'example',
      name: 'Example source',
      lang: 'en',
      baseUrl: '',

      // One page of the catalogue.
      async popular(page) {
        if (page > 1) return [];
        return __exampleTitles.map(function (item) {
          return {
            url: 'example://' + item.slug,
            title: item.title,
            author: item.author,
            description: item.description,
            genres: item.genres,
            status: 'COMPLETED'
          };
        });
      },

      // Search the catalogue.
      async search(query, page) {
        var needle = String(query || '').toLowerCase();
        var all = await this.popular(1);
        return all.filter(function (item) {
          return item.title.toLowerCase().indexOf(needle) !== -1;
        });
      },

      // The chapters of one title, newest last.
      async chapters(url) {
        var slug = url.replace('example://', '');
        var item = __exampleTitles.filter(function (entry) { return entry.slug === slug; })[0];
        if (!item) return [];

        return item.chapters.map(function (name, index) {
          return {
            url: url + '/chapter-' + (index + 1),
            name: 'Chapter ' + (index + 1) + ' · ' + name,
            number: index + 1,
            date: Date.now() - (item.chapters.length - index) * 604800000
          };
        });
      },

      // The pages of one chapter: image URLs, or "demo:<seed>" to have the app
      // draw the page.
      async pages(url) {
        var digits = Number(url.replace(/\D/g, '')) || 11;
        if (digits > 400) digits = digits % 400;
        var pages = [];
        for (var i = 0; i < 8; i++) {
          pages.push('demo:' + (digits * 31 + i * 7919));
        }
        return pages;
      }
    };
    """#
}
