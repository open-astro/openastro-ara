/// §38 sequence-editor mutation engine — pure, structural operations over the
/// RAW NINA Json.NET DOM (the `$type`/`$values` map the daemon stores verbatim),
/// NOT the lossy display tree. Every op returns a NEW body; the input is never
/// mutated (the source `SequenceDetail.body` is deeply unmodifiable), so the
/// result round-trips faithfully on Save (`PATCH /{id}`).
///
/// A node is addressed by a [NodePath]: the list of child indices from the root
/// (root = `[]`, its first child = `[0]`, that child's second child = `[0,1]`).
library;

import 'package:collection/collection.dart';

/// Child-index path from the root to a node. Empty = the root itself.
typedef NodePath = List<int>;

/// The ObservableCollection wrapper `$type` used for a container's `Items` when
/// the node being edited doesn't already carry one (e.g. a freshly-built
/// container). Matches the daemon's own templates so constructed bodies run.
const String itemsWrapperType =
    'System.Collections.ObjectModel.ObservableCollection`1[[OpenAstroAra.Sequencer.SequenceItem.ISequenceItem, OpenAstroAra.Sequencer]], System.ObjectModel';

/// The ObservableCollection wrapper `$type` for a container's `Conditions`
/// (loop/time/altitude conditions). Mirrors [itemsWrapperType] for the
/// `ISequenceCondition` element type the daemon's templates emit.
const String conditionsWrapperType =
    'System.Collections.ObjectModel.ObservableCollection`1[[OpenAstroAra.Sequencer.Conditions.ISequenceCondition, OpenAstroAra.Sequencer]], System.ObjectModel';

/// The ObservableCollection wrapper `$type` for a container's `Triggers`
/// (meridian flip, reconnect, …), for the `ISequenceTrigger` element type.
const String triggersWrapperType =
    'System.Collections.ObjectModel.ObservableCollection`1[[OpenAstroAra.Sequencer.Trigger.ISequenceTrigger, OpenAstroAra.Sequencer]], System.ObjectModel';

/// The child nodes of [node] — the daemon wraps `Items` as
/// `{ $type: ObservableCollection, $values: [...] }`, but tolerate a plain array
/// or a missing/!map `Items` (a leaf instruction) → empty list. The returned
/// list is a fresh, growable copy.
///
/// [Iterable.whereType] keeps only `Map` entries. Real Json.NET output never
/// puts a bare scalar in `$values` (a reference is emitted as the *object*
/// `{"$ref":"5"}`, which is a `Map` and passes through untouched), so in
/// practice nothing is dropped — the filter only guards against malformed input
/// and keeps index addressing within real child maps.
///
/// A `{"$ref":...}` handle inline in a container's `$values` would be addressed
/// as if it were a real node (and [setField] would write fields onto the handle,
/// producing invalid Json.NET). Tree-shaped NINA sequences never do this —
/// reference handles live on the referenced node as `$id`, not inline in a
/// child list — so a debug-only [assert] catches the assumption breaking early
/// without any release-build cost.
List<Map<String, dynamic>> childrenOf(Map<String, dynamic> node) {
  final items = node['Items'];
  final List raw;
  if (items is Map && items[r'$values'] is List) {
    raw = items[r'$values'] as List;
  } else if (items is List) {
    raw = items;
  } else {
    return <Map<String, dynamic>>[];
  }
  assert(
    raw.every((e) => e is! Map || !e.containsKey(r'$ref')),
    'childrenOf: a container\'s \$values holds a {"\$ref":...} reference handle; '
    'tree-shaped NINA sequences inline their nodes, so addressing this as a real '
    'child node would corrupt the body on edit.',
  );
  return raw.whereType<Map<String, dynamic>>().toList();
}

/// A copy of [node] whose `Items` holds [children] in the ObservableCollection
/// wrapper shape. The existing wrapper map is shallow-copied and only its
/// `$values` is replaced, so the wrapper's `$type` (keeping a NINA-namespaced
/// imported body's namespace) AND any other Json.NET metadata it carried —
/// e.g. a `$id` reference handle on the collection — survive the round-trip.
/// A node with no map wrapper (a leaf, or a plain-array `Items`) gets a fresh
/// wrapper typed [itemsWrapperType].
Map<String, dynamic> withChildren(
    Map<String, dynamic> node, List<Map<String, dynamic>> children) {
  final existing = node['Items'];
  final wrapper = existing is Map
      ? Map<String, dynamic>.from(existing.cast<String, dynamic>())
      // Json.NET reads `$type` only as an object's first member.
      : <String, dynamic>{r'$type': itemsWrapperType};
  wrapper[r'$values'] = children;
  return Map<String, dynamic>.of(node)..['Items'] = wrapper;
}

/// The loop conditions of [node] — a container wraps `Conditions` as
/// `{ $type: ObservableCollection, $values: [...] }` exactly like `Items`.
/// Tolerates a plain array or a missing/!map `Conditions` (a leaf, or a
/// condition-less container) → empty list. The returned list is a fresh,
/// growable copy. Mirrors [childrenOf] for the parallel collection.
List<Map<String, dynamic>> conditionsOf(Map<String, dynamic> node) {
  final conditions = node['Conditions'];
  final List raw;
  if (conditions is Map && conditions[r'$values'] is List) {
    raw = conditions[r'$values'] as List;
  } else if (conditions is List) {
    raw = conditions;
  } else {
    return <Map<String, dynamic>>[];
  }
  return raw.whereType<Map<String, dynamic>>().toList();
}

/// A copy of [node] whose `Conditions` holds [conditions] in the
/// ObservableCollection wrapper shape. The existing wrapper map is shallow-copied
/// and only its `$values` replaced (so its `$type` / any `$id` survive); a node
/// with no map wrapper gets a fresh one typed [conditionsWrapperType]. Mirrors
/// [withChildren].
Map<String, dynamic> withConditions(
    Map<String, dynamic> node, List<Map<String, dynamic>> conditions) {
  final existing = node['Conditions'];
  final wrapper = existing is Map
      ? Map<String, dynamic>.from(existing.cast<String, dynamic>())
      // Json.NET reads `$type` only as an object's first member.
      : <String, dynamic>{r'$type': conditionsWrapperType};
  wrapper[r'$values'] = conditions;
  return Map<String, dynamic>.of(node)..['Conditions'] = wrapper;
}

/// Append [condition] to the `Conditions` of the container at [containerPath];
/// returns a new root. Parallels [insertChild] for the conditions collection.
Map<String, dynamic> addCondition(Map<String, dynamic> root,
        NodePath containerPath, Map<String, dynamic> condition) =>
    _rebuild(root, containerPath, (container) {
      final conditions = conditionsOf(container)..add(condition);
      return withConditions(container, conditions);
    });

/// Remove the condition at [index] from the container at [containerPath];
/// returns a new root. Throws [RangeError] if [index] is out of range.
Map<String, dynamic> removeConditionAt(
        Map<String, dynamic> root, NodePath containerPath, int index) =>
    _rebuild(root, containerPath, (container) {
      final conditions = conditionsOf(container);
      if (index < 0 || index >= conditions.length) {
        throw RangeError('removeConditionAt index $index out of range');
      }
      conditions.removeAt(index);
      return withConditions(container, conditions);
    });

/// Set scalar field [key] to [value] on the condition at [index] of the
/// container at [containerPath]; returns a new root. Throws [RangeError] if
/// [index] is out of range.
Map<String, dynamic> setConditionField(Map<String, dynamic> root,
        NodePath containerPath, int index, String key, Object? value) =>
    _rebuild(root, containerPath, (container) {
      final conditions = conditionsOf(container);
      if (index < 0 || index >= conditions.length) {
        throw RangeError('setConditionField index $index out of range');
      }
      conditions[index] = Map<String, dynamic>.of(conditions[index])..[key] = value;
      return withConditions(container, conditions);
    });

/// The triggers of [node] — a container wraps `Triggers` as
/// `{ $type: ObservableCollection, $values: [...] }` exactly like `Items` /
/// `Conditions`. Tolerates a plain array or a missing/!map `Triggers` (a leaf, or
/// a trigger-less container) → empty list. The returned list is a fresh, growable
/// copy. Mirrors [conditionsOf] for the parallel collection.
List<Map<String, dynamic>> triggersOf(Map<String, dynamic> node) {
  final triggers = node['Triggers'];
  final List raw;
  if (triggers is Map && triggers[r'$values'] is List) {
    raw = triggers[r'$values'] as List;
  } else if (triggers is List) {
    raw = triggers;
  } else {
    return <Map<String, dynamic>>[];
  }
  return raw.whereType<Map<String, dynamic>>().toList();
}

/// A copy of [node] whose `Triggers` holds [triggers] in the ObservableCollection
/// wrapper shape (existing wrapper shallow-copied so its `$type`/`$id` survive; a
/// node with no map wrapper gets a fresh one typed [triggersWrapperType]). Mirrors
/// [withConditions].
Map<String, dynamic> withTriggers(
    Map<String, dynamic> node, List<Map<String, dynamic>> triggers) {
  final existing = node['Triggers'];
  final wrapper = existing is Map
      ? Map<String, dynamic>.from(existing.cast<String, dynamic>())
      // Json.NET reads `$type` only as an object's first member.
      : <String, dynamic>{r'$type': triggersWrapperType};
  wrapper[r'$values'] = triggers;
  return Map<String, dynamic>.of(node)..['Triggers'] = wrapper;
}

/// Append [trigger] to the `Triggers` of the container at [containerPath];
/// returns a new root. Parallels [addCondition] for the triggers collection.
Map<String, dynamic> addTrigger(Map<String, dynamic> root,
        NodePath containerPath, Map<String, dynamic> trigger) =>
    _rebuild(root, containerPath, (container) {
      final triggers = triggersOf(container)..add(trigger);
      return withTriggers(container, triggers);
    });

/// Remove the trigger at [index] from the container at [containerPath]; returns a
/// new root. Throws [RangeError] if [index] is out of range.
Map<String, dynamic> removeTriggerAt(
        Map<String, dynamic> root, NodePath containerPath, int index) =>
    _rebuild(root, containerPath, (container) {
      final triggers = triggersOf(container);
      if (index < 0 || index >= triggers.length) {
        throw RangeError('removeTriggerAt index $index out of range');
      }
      triggers.removeAt(index);
      return withTriggers(container, triggers);
    });

/// Set scalar field [key] to [value] on the trigger at [index] of the container
/// at [containerPath]; returns a new root. Throws [RangeError] if [index] is out
/// of range.
Map<String, dynamic> setTriggerField(Map<String, dynamic> root,
        NodePath containerPath, int index, String key, Object? value) =>
    _rebuild(root, containerPath, (container) {
      final triggers = triggersOf(container);
      if (index < 0 || index >= triggers.length) {
        throw RangeError('setTriggerField index $index out of range');
      }
      triggers[index] = Map<String, dynamic>.of(triggers[index])..[key] = value;
      return withTriggers(container, triggers);
    });

/// Whether [node] can hold child instructions (a container) rather than being a
/// leaf instruction. Containers carry an `Items` collection and/or a
/// `.Container.` `$type` (true for both the native OpenAstroAra and imported
/// NINA namespaces); leaf instructions have neither. Used to reject inserting a
/// child into a leaf, which would otherwise graft a spurious `Items` wrapper
/// onto an instruction node.
bool isContainer(Map<String, dynamic> node) {
  if (node['Items'] != null) return true;
  final type = node[r'$type'];
  return type is String && type.contains('.Container.');
}

/// The node at [path], or null if any index is out of range. [path] `[]` → root.
Map<String, dynamic>? nodeAt(Map<String, dynamic> root, NodePath path) {
  var node = root;
  for (final i in path) {
    final kids = childrenOf(node);
    if (i < 0 || i >= kids.length) return null;
    node = kids[i];
  }
  return node;
}

/// Rebuild the spine from [node] to [path], applying [op] to the addressed node
/// and re-threading new parent maps back up. Untouched subtrees are shared (not
/// copied). Throws [RangeError] if [path] addresses a missing child. [depth] is
/// the recursion cursor into [path] (an index instead of repeated
/// `sublist` allocation — O(depth) total, not O(depth²)).
Map<String, dynamic> _rebuild(Map<String, dynamic> node, NodePath path,
    Map<String, dynamic> Function(Map<String, dynamic>) op,
    [int depth = 0]) {
  if (depth == path.length) return op(node);
  final kids = childrenOf(node);
  final i = path[depth];
  if (i < 0 || i >= kids.length) {
    throw RangeError('node path index $i out of range (${kids.length} children)');
  }
  kids[i] = _rebuild(kids[i], path, op, depth + 1);
  return withChildren(node, kids);
}

/// Set scalar field [key] to [value] on the node at [path]; returns a new root.
Map<String, dynamic> setField(
        Map<String, dynamic> root, NodePath path, String key, Object? value) =>
    _rebuild(root, path, (n) => Map<String, dynamic>.of(n)..[key] = value);

/// Insert [newNode] as a child of the container at [parentPath] at [index];
/// returns a new root. [index] is a *destination* slot, so it's clamped to
/// `0..childCount` (a buggy out-of-range index lands at the nearest end rather
/// than throwing) — consistent with [reorderChild]'s `newIndex`.
Map<String, dynamic> insertChild(Map<String, dynamic> root, NodePath parentPath,
        int index, Map<String, dynamic> newNode) =>
    _rebuild(root, parentPath, (parent) {
      final kids = childrenOf(parent);
      kids.insert(index.clamp(0, kids.length), newNode);
      return withChildren(parent, kids);
    });

/// Remove the node at [path] from its parent; returns a new root. [path] must be
/// non-empty (the root can't be removed).
Map<String, dynamic> removeAt(Map<String, dynamic> root, NodePath path) {
  if (path.isEmpty) {
    throw ArgumentError('removeAt cannot remove the root (empty path)');
  }
  final parentPath = path.sublist(0, path.length - 1);
  final index = path.last;
  return _rebuild(root, parentPath, (parent) {
    final kids = childrenOf(parent);
    if (index < 0 || index >= kids.length) {
      throw RangeError('removeAt index $index out of range');
    }
    kids.removeAt(index);
    return withChildren(parent, kids);
  });
}

/// Reorder a child of the container at [parentPath] from [oldIndex] to
/// [newIndex] (the common drag-to-reorder case); returns a new root.
///
/// [newIndex] follows Flutter's `ReorderableListView.onReorder` **pre-removal**
/// convention — the slot in the *original* list the item is dropped before — so
/// the UI can wire `onReorder` straight through with no off-by-one adjustment.
/// The standard `if (oldIndex < newIndex) newIndex--` normalisation is absorbed
/// here, then [newIndex] is clamped to `0..N` (post-removal count), so a drop at
/// the end lands last. [oldIndex] *selects an existing child* and throws
/// [RangeError] when out of range.
Map<String, dynamic> reorderChild(Map<String, dynamic> root, NodePath parentPath,
        int oldIndex, int newIndex) =>
    _rebuild(root, parentPath, (parent) {
      final kids = childrenOf(parent);
      if (oldIndex < 0 || oldIndex >= kids.length) {
        throw RangeError('reorderChild oldIndex $oldIndex out of range');
      }
      // Flutter delivers newIndex against the pre-removal list; once oldIndex is
      // pulled out, every slot after it shifts down by one.
      final target = oldIndex < newIndex ? newIndex - 1 : newIndex;
      final node = kids.removeAt(oldIndex);
      kids.insert(target.clamp(0, kids.length), node);
      return withChildren(parent, kids);
    });

/// Whether [ancestor] is [path] itself or one of its ancestors — i.e. [ancestor]
/// is a prefix of [path]. Used to reject dropping a subtree into itself or a
/// descendant in [moveSubtree].
bool isAncestorOrSelf(NodePath ancestor, NodePath path) {
  if (ancestor.length > path.length) return false;
  for (var i = 0; i < ancestor.length; i++) {
    if (ancestor[i] != path[i]) return false;
  }
  return true;
}

/// Move the subtree at [fromPath] to be a child of the container at
/// [toParentPath], inserted at [toIndex] (clamped) in that container's child list
/// **as it exists after the moved node is removed** (a post-removal index — note
/// this differs from [reorderChild], which takes a *pre-removal* Flutter
/// `onReorder` index; a UI drop handler that reuses an onReorder index for a
/// same-container move must convert it). Returns a new root. This is the
/// drag-and-drop reparent primitive (cross-container move); a same-container move
/// just reorders.
///
/// Throws [ArgumentError] if [fromPath] is empty (the root can't move) or if
/// [toParentPath] is [fromPath] or a descendant of it (a subtree can't move into
/// itself — it would orphan the destination or cycle). Throws [RangeError] if
/// [fromPath] doesn't resolve, or if [toParentPath] is otherwise unresolvable
/// (propagated from [insertChild] / `_rebuild`) — callers that take a path from
/// untrusted UI state should pre-validate, as [SequenceEditorController.moveNodeTo]
/// does.
///
/// Removal only mutates the sibling list at [fromPath]'s parent (depth
/// `p = fromPath.length - 1`), so afterwards exactly one element of
/// [toParentPath] can have shifted: the one at depth `p`, when it shares
/// [fromPath]'s parent prefix and sat after the removed index. That single index
/// is decremented before the insert; deeper indices address lists the removal
/// never touched.
Map<String, dynamic> moveSubtree(Map<String, dynamic> root, NodePath fromPath,
    NodePath toParentPath, int toIndex) {
  if (fromPath.isEmpty) {
    throw ArgumentError('moveSubtree cannot move the root (empty fromPath)');
  }
  final node = nodeAt(root, fromPath);
  if (node == null) {
    throw RangeError('moveSubtree fromPath does not resolve');
  }
  if (isAncestorOrSelf(fromPath, toParentPath)) {
    throw ArgumentError(
        'moveSubtree cannot move a node into itself or one of its descendants');
  }
  final removed = removeAt(root, fromPath);
  final p = fromPath.length - 1;
  final adjustedParent = List<int>.of(toParentPath);
  if (adjustedParent.length > p &&
      isAncestorOrSelf(fromPath.sublist(0, p), adjustedParent) &&
      adjustedParent[p] > fromPath[p]) {
    adjustedParent[p] -= 1;
  }
  return insertChild(removed, adjustedParent, toIndex, node);
}

/// One setting changed on a node, or on one of its conditions or triggers
/// (#2168): what the daemon's live `run/fields` op takes. [target] is `item`
/// (the node at [path]), `condition` or `trigger` (then [index] picks it).
class FieldChange {
  final NodePath path;
  final String target;
  final int? index;
  final String key;
  final Object? value;

  const FieldChange({
    required this.path,
    required this.target,
    this.index,
    required this.key,
    required this.value,
  });

  Map<String, dynamic> toJson() => {
        'path': path,
        'target': target,
        'index': index,
        'key': key,
        'value': value,
      };

  @override
  String toString() =>
      'FieldChange($target ${path.join('.')}${index == null ? '' : '#$index'} $key=$value)';
}

const DeepCollectionEquality _fieldEquality = DeepCollectionEquality();

/// The structure keys a field diff never reports: children, the rule lists,
/// and Json.NET metadata (`$type`, `$id`, …).
bool _isStructureKey(String key) =>
    key == 'Items' || key == 'Conditions' || key == 'Triggers' || key.startsWith(r'$');

void _diffFields(Map<String, dynamic> a, Map<String, dynamic> b, NodePath path,
    String target, int? index, List<FieldChange> out) {
  for (final key in {...a.keys, ...b.keys}) {
    if (_isStructureKey(key)) continue;
    if (_fieldEquality.equals(a[key], b[key])) continue;
    out.add(FieldChange(
        path: path, target: target, index: index, key: key, value: b[key]));
  }
}

/// The settings that differ between [original] and [edited] — only the keys
/// that changed, never whole nodes, so a live save never writes back the run's
/// own counters (frames taken, loops done) from a stale copy (#2168). Null when
/// the two bodies differ in shape (a node, condition or trigger added, removed,
/// moved or swapped for another kind): that is not a field edit.
List<FieldChange>? scalarFieldChanges(
    Map<String, dynamic> original, Map<String, dynamic> edited) {
  final out = <FieldChange>[];
  bool walk(Map<String, dynamic> a, Map<String, dynamic> b, NodePath path) {
    if (a[r'$type'] != b[r'$type']) return false;
    _diffFields(a, b, path, 'item', null, out);
    for (final (target, of) in [
      ('condition', conditionsOf),
      ('trigger', triggersOf),
    ]) {
      final ra = of(a), rb = of(b);
      if (ra.length != rb.length) return false;
      for (var i = 0; i < ra.length; i++) {
        if (ra[i][r'$type'] != rb[i][r'$type']) return false;
        _diffFields(ra[i], rb[i], path, target, i, out);
      }
    }
    final ka = childrenOf(a), kb = childrenOf(b);
    if (ka.length != kb.length) return false;
    for (var i = 0; i < ka.length; i++) {
      if (!walk(ka[i], kb[i], <int>[...path, i])) return false;
    }
    return true;
  }

  return walk(original, edited, const []) ? out : null;
}

/// The class name of a node's `$type`, without namespace or assembly:
/// `NINA.Sequencer.SequenceItem.Imaging.TakeExposure, NINA.Sequencer` →
/// `TakeExposure`. A NINA import and the daemon's own copy name the same class
/// with different namespaces, so a match compares this part only.
String? _shortType(Object? type) {
  if (type is! String) return null;
  final cls = type.split(',').first.trim();
  return cls.substring(cls.lastIndexOf('.') + 1);
}

/// Whether [node] is of [type], by class name: the templates and imported plans
/// hold `NINA.…` nodes beside Ara's own.
bool isType(Map<String, dynamic> node, String type) =>
    _shortType(node[r'$type']) == _shortType(type);

/// Where the node at [path] in [from] is in [to], found level by level by
/// kind and name (#2168): positions shift when an item is added, removed or
/// moved, so a stale position could point at a different item. Among siblings
/// of the same kind and name, the k-th one stays the k-th one. [edited] (the
/// same shape as [from]) adds the node's edited name as a second accepted
/// name, so a renamed item still matches. Null when the node is gone.
NodePath? mapNodePath(
    Map<String, dynamic> from, Map<String, dynamic> to, NodePath path,
    {Map<String, dynamic>? edited}) {
  var a = from;
  Map<String, dynamic>? e = edited;
  var b = to;
  final out = <int>[];
  for (final i in path) {
    final ka = childrenOf(a), kb = childrenOf(b);
    if (i < 0 || i >= ka.length) return null;
    final ke = e == null ? null : childrenOf(e);
    final node = ka[i];
    final type = _shortType(node[r'$type']);
    final names = {node['Name'], if (ke != null && i < ke.length) ke[i]['Name']};
    bool same(Map<String, dynamic> n) =>
        _shortType(n[r'$type']) == type && names.contains(n['Name']);
    var k = 0;
    for (var j = 0; j < i; j++) {
      if (same(ka[j])) k++;
    }
    var found = -1;
    for (var j = 0; j < kb.length; j++) {
      if (!same(kb[j])) continue;
      if (k == 0) {
        found = j;
        break;
      }
      k--;
    }
    if (found < 0) return null;
    out.add(found);
    a = node;
    e = (ke != null && i < ke.length) ? ke[i] : null;
    b = kb[found];
  }
  return out;
}

/// The same rule for a loop rule or trigger: the k-th one of its kind on the
/// node stays the k-th one. Null when there is no such one.
int? _mapRuleIndex(
    List<Map<String, dynamic>> from, List<Map<String, dynamic>> to, int index) {
  if (index < 0 || index >= from.length) return null;
  final type = _shortType(from[index][r'$type']);
  var k = 0;
  for (var j = 0; j < index; j++) {
    if (_shortType(from[j][r'$type']) == type) k++;
  }
  for (var j = 0; j < to.length; j++) {
    if (_shortType(to[j][r'$type']) != type) continue;
    if (k == 0) return j;
    k--;
  }
  return null;
}

/// #2168 — move unsaved setting edits ([changes], made on [from]; [edited] is
/// the edited copy) onto a newer copy [to] of the plan. `kept` are the edits
/// re-addressed to the same items in [to]; `lost` are the ones whose item is
/// gone (removed elsewhere).
({List<FieldChange> kept, List<FieldChange> lost}) rebaseFieldChanges(
    Map<String, dynamic> from,
    Map<String, dynamic> edited,
    Map<String, dynamic> to,
    List<FieldChange> changes) {
  final kept = <FieldChange>[], lost = <FieldChange>[];
  for (final c in changes) {
    final path = mapNodePath(from, to, c.path, edited: edited);
    int? index = c.index;
    if (path != null && c.target != 'item') {
      final of = c.target == 'condition' ? conditionsOf : triggersOf;
      index = _mapRuleIndex(
          of(nodeAt(from, c.path)!), of(nodeAt(to, path)!), c.index ?? -1);
    }
    if (path == null || (c.target != 'item' && index == null)) {
      lost.add(c);
      continue;
    }
    kept.add(FieldChange(
        path: path, target: c.target, index: index, key: c.key, value: c.value));
  }
  return (kept: kept, lost: lost);
}

/// [body] with every one of [changes] set. [body] can be another copy of the
/// plan than the one they were made on, with other objects under their ids.
Map<String, dynamic> applyFieldChanges(
    Map<String, dynamic> body, List<FieldChange> changes) {
  var out = body;
  for (final c in changes) {
    out = switch (c.target) {
      'condition' => setConditionField(out, c.path, c.index!, c.key, copyOfValue(c.value)),
      'trigger' => setTriggerField(out, c.path, c.index!, c.key, copyOfValue(c.value)),
      _ => setField(out, c.path, c.key, copyOfValue(c.value)),
    };
  }
  return out;
}

/// The objects in [root] by their `$id`.
Map<String, Map> objectsById(Object? root) {
  final ids = <String, Map>{};
  void index(Object? v) {
    if (v is Map) {
      final id = v[r'$id'];
      if (id is String) ids[id] = v;
      v.values.forEach(index);
    } else if (v is List) {
      v.forEach(index);
    }
  }

  index(root);
  return ids;
}

/// [value], a setting of a stored plan, to write at another place of it: without
/// its `$id`s, because the rig does not load a plan where two objects have the
/// same one. A `$ref` to a part of [value] itself becomes a copy of that part.
/// Not for a step: its `Parent` refers back to it.
Object? copyOfValue(Object? value) {
  final own = objectsById(value);
  Object? copy(Object? v) => switch (v) {
    {r'$ref': final id} when own.containsKey(id) => copy(own[id]),
    Map m => <String, dynamic>{
      for (final e in m.entries)
        if (e.key != r'$id') e.key as String: copy(e.value),
    },
    List l => [for (final e in l) copy(e)],
    _ => v,
  };
  return copy(value);
}
