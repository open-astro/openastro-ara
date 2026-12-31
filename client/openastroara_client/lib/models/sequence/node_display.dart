/// §38 display metadata for a raw NINA node — pure mappings from a node map to
/// the label/icon the editor surfaces. Lives in the model layer so both the
/// tree view and the field panel (and future editor widgets) share one source
/// without coupling to each other.
library;

import 'package:material_ui/material_ui.dart' show IconData, Icons;

import 'instruction_catalog.dart';
import 'nina_dom.dart';

/// The label to show for [node]: a container's user-given `Name` first (so
/// "Ha x20" shows, not the generic "Sequential Instruction Set" catalog label),
/// then the catalog instruction label when known, else the short `$type`.
String nodeLabel(Map<String, dynamic> node) {
  final type = node[r'$type'];
  // A container is user-named — its own Name wins over the catalog label.
  if (isContainer(node)) {
    final name = node['Name'];
    final def = type is String ? instructionForType(type) : null;
    if (name is String && name.isNotEmpty && name != def?.label) return name;
    // §38 — a Deep Sky Object container is identified by its target, not a user-given Name
    // (NINA often leaves Name empty, and a new block has its catalog label). Prefer the target
    // name so a plan reads by target.
    // Gated on the DSO type so another container that happens to carry a 'Target' isn't relabelled.
    if (type == deepSkyObjectContainerType) {
      final target = node['Target'];
      if (target is Map) {
        final targetName = target['TargetName'];
        if (targetName is String && targetName.isNotEmpty) return targetName;
      }
    }
  }
  if (type is String) {
    final def = instructionForType(type);
    if (def != null) return def.label;
  }
  return shortTypeName(type) ?? 'Unknown';
}

/// The icon for [node]: the catalog icon when known, a folder for an unknown
/// container, else a generic instruction glyph.
IconData nodeIcon(Map<String, dynamic> node) {
  final type = node[r'$type'];
  if (type is String) {
    final def = instructionForType(type);
    if (def != null) return def.icon;
  }
  return isContainer(node) ? Icons.account_tree_outlined : Icons.help_outline;
}

/// `'A.B.C, Asm'` → `'C'`; null/non-string/degenerate (empty or trailing-dot
/// like `'A., Asm'`) → null, so [nodeLabel] falls through to `'Unknown'`.
String? shortTypeName(Object? type) {
  if (type is! String || type.isEmpty) return null;
  final beforeComma = type.split(',').first.trim();
  final lastDot = beforeComma.lastIndexOf('.');
  final short = lastDot >= 0 ? beforeComma.substring(lastDot + 1) : beforeComma;
  return short.isEmpty ? null : short;
}
