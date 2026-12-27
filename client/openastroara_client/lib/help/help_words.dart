import '../l10n/help_pt_br.dart';
import '../l10n/l10n.dart';
import 'registry.dart';

extension HelpInLanguage on Help {
  /// This entry in the language of [l10n]; English while it has no other words.
  /// The English title stays a search word, for people who know the English name.
  Help inLanguage(AppLocalizations l10n) {
    final words = l10n.localeName == 'pt_BR' ? helpPtBr[key] : null;
    if (words == null) return this;
    return Help(
      key: key,
      title: words.title,
      body: words.body,
      learnMoreUrl: learnMoreUrl,
      relatedHelpKeys: relatedHelpKeys,
      relatedSettings: relatedSettings,
      keywords: [...keywords, title],
      driverNotes: words.driverNotes,
    );
  }

  /// What the tooltip of an info button shows after the title. A dot inside a
  /// number, an address or "e.g." does not end the sentence.
  String get firstSentence {
    final end = _sentenceEnd.firstMatch(body);
    return end == null ? body : body.substring(0, end.end);
  }
}

final _sentenceEnd = RegExp(r'(?<!\be\.g|\bi\.e|\bvs)[.?!](?=\s|$)');
