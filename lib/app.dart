/// What every page works with: the music, the library, the account, the settings, the songs saved on
/// the phone, the listening history and Samples. They are made once when the app starts (see main.dart)
/// and live as long as the app.
library;

import 'account.dart';
import 'audio.dart';
import 'downloads.dart';
import 'history.dart';
import 'library.dart';
import 'recommend.dart';
import 'samples.dart';
import 'settings.dart';
import 'together.dart';

/// This version of the phone app (pubspec.yaml's, for what the app says about itself).
const appVersion = '0.3.3';

class App {
  static late MixtapeAudio audio;
  static late Library library;
  static late Account account;
  static late Settings settings;
  static late History history;
  static late Together together;

  static Downloads get downloads => Downloads.the;

  static Samples? _samples;

  /// Samples, made the first time it opens.
  static Samples get samples => _samples ??= Samples(
        find: Recommend.samples,
        unwanted: library.isHidden,
      );
}
