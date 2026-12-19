import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/guider/guider_choice_state.dart';

void main() {
  const names = {
    '127.0.0.1:6800|camera/1': 'ZWO ASI120MM Mini',
    '127.0.0.1:6800|telescope/0': 'iOptron HAE29C EQ',
  };

  test('the bare "Alpaca Mount" goes once the real mounts are listed', () {
    // stellavita 2026-12-18: the bare choice was picked in setup, the guider
    // refused it ("invalid mount selection") and guided with no mount.
    final options = mergedAlpacaOptions(
        const ['Alpaca Mount'], 'telescope', 'Mount', names,
        onlyEndpoint: '127.0.0.1:6800');
    expect(options, ['Alpaca Mount [127.0.0.1:6800/0]']);
  });

  test('the bare choice stays when no server is known', () {
    expect(
        mergedAlpacaOptions(const ['Alpaca Mount'], 'telescope', 'Mount', const {}),
        ['Alpaca Mount']);
  });

  test('setup fills in the one mount on the guide camera server', () {
    expect(onlyAlpacaChoiceOn('telescope', 'Mount', names, '127.0.0.1:6800'),
        'Alpaca Mount [127.0.0.1:6800/0]');
    expect(onlyAlpacaChoiceOn('telescope', 'Mount', names, null), isNull);
    expect(
        onlyAlpacaChoiceOn('telescope', 'Mount', {
          ...names,
          '127.0.0.1:6800|telescope/1': 'Second mount',
        }, '127.0.0.1:6800'),
        isNull);
  });

  test('one Alpaca server on several addresses lists its devices once, on localhost', () {
    // stellavita 2026-12-18: 127.0.0.1, 172.24.1.1 and 192.168.8.123 are one
    // AlpacaBridge, and setup listed every camera three times.
    final collapsed = collapseSameAlpacaServers((
      names: {
        '192.168.8.123:6800|camera/1': 'ZWO ASI120MM Mini',
        '172.24.1.1:6800|camera/1': 'ZWO ASI120MM Mini',
        '127.0.0.1:6800|camera/1': 'ZWO ASI120MM Mini',
        '192.168.8.50:11111|camera/0': 'Other rig camera',
      },
      uniqueIds: {
        '192.168.8.123:6800|camera/1': 'abc',
        '172.24.1.1:6800|camera/1': 'abc',
        '127.0.0.1:6800|camera/1': 'abc',
        '192.168.8.50:11111|camera/0': 'xyz',
      },
    ));
    expect(collapsed.names.keys,
        unorderedEquals(['127.0.0.1:6800|camera/1', '192.168.8.50:11111|camera/0']));
    expect(mergedAlpacaOptions(const [], 'camera', 'Camera', collapsed.names),
        unorderedEquals(['Alpaca Camera [127.0.0.1:6800/1]', 'Alpaca Camera [192.168.8.50:11111/0]']));
  });
}
