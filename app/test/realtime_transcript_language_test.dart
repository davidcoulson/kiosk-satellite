import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_satellite/managers/voice/realtime/realtime_backend.dart';

void main() {
  test('a transcript in another script does not fit a Latin-script kiosk', () {
    expect(transcriptFitsLanguage('そう。', 'en'), isFalse);
    expect(transcriptFitsLanguage('그만', 'en-US'), isFalse);
    expect(transcriptFitsLanguage('Стоп', 'de'), isFalse);
    expect(transcriptFitsLanguage('Stop.', 'en'), isTrue);
    expect(transcriptFitsLanguage('Play 少女時代', 'en'), isTrue);
    expect(transcriptFitsLanguage('42?', 'en'), isTrue);
    expect(transcriptFitsLanguage('', 'en'), isTrue);
    // Languages in other scripts, and no language at all, are not judged.
    expect(transcriptFitsLanguage('そう。', 'zh-CN'), isTrue);
    expect(transcriptFitsLanguage('Stop', 'ru'), isTrue);
    expect(transcriptFitsLanguage('そう。', ''), isTrue);
  });
}
