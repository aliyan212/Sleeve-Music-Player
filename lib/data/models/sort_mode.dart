

enum SortMode {
  // Title
  titleAsc,
  titleDesc,
  // Album
  albumAsc,
  albumDesc,
  // Track Artist (strictly song artist, not confused with album artist)
  artistAsc,
  artistDesc,
  // Album Artist
  albumArtistAsc,
  albumArtistDesc,
  // Album Artist & Year
  albumArtistYearAsc,
  albumArtistYearDesc,
  // Composer
  composerAsc,
  composerDesc,
  // Genre
  genreAsc,
  genreDesc,
  // Release Year
  yearAsc,
  yearDesc,
  // Duration
  durationAsc,
  durationDesc,
  // Track Number
  trackAsc,
  trackDesc,
  // Most Played / Play Count
  mostPlayed,
  leastPlayed;

  // Backwards-compatible aliases for existing code and test suites
  static const SortMode artist = SortMode.artistAsc;
  static const SortMode albumArtist = SortMode.albumArtistAsc;
  static const SortMode year = SortMode.yearAsc;
  static const SortMode albumArtistYear = SortMode.albumArtistYearAsc;

  bool get isNumeric {
    switch (this) {
      case SortMode.yearAsc:
      case SortMode.yearDesc:
      case SortMode.durationAsc:
      case SortMode.durationDesc:
      case SortMode.trackAsc:
      case SortMode.trackDesc:
      case SortMode.mostPlayed:
      case SortMode.leastPlayed:
        return true;
      default:
        return false;
    }
  }

  String get label {
    switch (this) {
      case SortMode.titleAsc:
        return 'Title A→Z';
      case SortMode.titleDesc:
        return 'Title Z→A';
      case SortMode.albumAsc:
        return 'Album A→Z';
      case SortMode.albumDesc:
        return 'Album Z→A';
      case SortMode.artistAsc:
        return 'Artist A→Z';
      case SortMode.artistDesc:
        return 'Artist Z→A';
      case SortMode.albumArtistAsc:
        return 'Album Artist A→Z';
      case SortMode.albumArtistDesc:
        return 'Album Artist Z→A';
      case SortMode.albumArtistYearAsc:
        return 'Artist & Year';
      case SortMode.albumArtistYearDesc:
        return 'Artist & Year ↓';
      case SortMode.composerAsc:
        return 'Composer A→Z';
      case SortMode.composerDesc:
        return 'Composer Z→A';
      case SortMode.genreAsc:
        return 'Genre A→Z';
      case SortMode.genreDesc:
        return 'Genre Z→A';
      case SortMode.yearAsc:
        return 'Year ↑';
      case SortMode.yearDesc:
        return 'Year ↓';
      case SortMode.durationAsc:
        return 'Shortest';
      case SortMode.durationDesc:
        return 'Longest';
      case SortMode.trackAsc:
        return 'Track # ↑';
      case SortMode.trackDesc:
        return 'Track # ↓';
      case SortMode.mostPlayed:
        return 'Most Played';
      case SortMode.leastPlayed:
        return 'Least Played';
    }
  }
}