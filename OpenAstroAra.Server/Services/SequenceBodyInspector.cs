#region "copyright"

/*
    Copyright (c) 2026 Open Astro and the OpenAstro Ara contributors

    This file is part of OpenAstro Ara (forked from N.I.N.A.).

    This Source Code Form is subject to the terms of the Mozilla Public
    License, v. 2.0. If a copy of the MPL was not distributed with this
    file, You can obtain one at http://mozilla.org/MPL/2.0/.
*/

#endregion "copyright"

using System.Text.Json;

namespace OpenAstroAra.Server.Services;

/// <summary>
/// Lightweight structural read of a §38.1 sequence body. Walks the JSON
/// DOM and counts instruction nodes + target containers without
/// instantiating the library's full <c>ISequenceRootContainer</c> graph
/// (which depends on the §38 orchestrator + a constructed
/// <c>ISequencerFactory</c>).
///
/// Used by <see cref="FileSequenceService.ListAsync"/> to populate the
/// <see cref="OpenAstroAra.Server.Contracts.SequenceListItemDto.InstructionCount"/>
/// + <c>TargetCount</c> fields so the WILMA sequence list shows real
/// values instead of zeros.
///
/// Detection rules (best-effort against NINA's verbatim schema):
/// <list type="bullet">
///   <item><b>Instruction</b>: any object whose <c>$type</c> ends with
///     <c>".SequenceItem.&lt;Something&gt;, NINA.Sequencer"</c> or starts
///     with the <c>"OpenAstroAra.Sequencer.SequenceItem."</c> namespace
///     path. Heuristic — robust enough to count without parsing the full
///     polymorphic graph. A list whose <i>elements</i> are sequence items
///     (NINA's <c>ObservableCollection`1[[…ISequenceItem…]]</c>) is not one.</item>
///   <item><b>Target</b>: any object whose <c>$type</c> ends with
///     <c>"DeepSkyObjectContainer, NINA.Sequencer"</c> or its
///     <c>OpenAstroAra.Sequencer</c> equivalent, and outside of one any
///     container that itself holds a go-to (a slew to RA/Dec, or Center and
///     Rotate).</item>
/// </list>
/// </summary>
/// <summary>Instruction/target counts produced by <see cref="SequenceBodyInspector.Inspect"/>.</summary>
public sealed record SequenceBodyStats(int InstructionCount, int TargetCount);

public static class SequenceBodyInspector {

    public static SequenceBodyStats Inspect(JsonElement body) {
        if (body.ValueKind != JsonValueKind.Object) return new SequenceBodyStats(0, 0);
        var instructions = 0;
        var targets = 0;
        Walk(body, false, ref instructions, ref targets);
        return new SequenceBodyStats(instructions, targets);
    }

    private static void Walk(JsonElement node, bool insideTarget, ref int instructions, ref int targets) {
        switch (node.ValueKind) {
            case JsonValueKind.Object:
                if (node.TryGetProperty("$type", out var typeProp) && typeProp.ValueKind == JsonValueKind.String) {
                    var typeName = typeProp.GetString() ?? string.Empty;
                    if (LooksLikeInstruction(typeName)) instructions++;
                    if (LooksLikeTarget(typeName)) {
                        targets++;
                        insideTarget = true;
                    } else if (!insideTarget && IsGoToTargetContainer(typeName, node)) {
                        targets++;
                    }
                }
                foreach (var prop in node.EnumerateObject()) {
                    Walk(prop.Value, insideTarget, ref instructions, ref targets);
                }
                break;
            case JsonValueKind.Array:
                foreach (var item in node.EnumerateArray()) {
                    Walk(item, insideTarget, ref instructions, ref targets);
                }
                break;
        }
    }

    private static bool LooksLikeInstruction(string typeName) {
        // The type itself, without the element type of a list.
        var type = typeName.Split('[', 2)[0];
        return type.Contains(".SequenceItem.", System.StringComparison.Ordinal) &&
            !type.Contains(".SequenceItem.Container.", System.StringComparison.Ordinal);
    }

    private static bool LooksLikeTarget(string typeName) =>
        typeName.Contains("DeepSkyObjectContainer", System.StringComparison.Ordinal);

    /// <summary>The client's §36 multi-target night plans emit target blocks as plain
    /// SequentialContainers each holding that target's own go-to: SlewScopeToRaDec, or
    /// CenterAndRotate for a target with a framing angle, or both. Count a container with a DIRECT
    /// go-to child as a target, once, so those plans don't list as "0 target(s)". Direct children
    /// only: the session root holds no go-to itself (its target blocks do), so it is not
    /// double-counted. A container inside a DeepSkyObjectContainer is part of that target and is
    /// not asked.</summary>
    private static bool IsGoToTargetContainer(string typeName, JsonElement node) {
        if (!typeName.Contains(".Container.", System.StringComparison.Ordinal)) return false;
        if (!node.TryGetProperty("Items", out var items)) return false;
        var values = items;
        if (items.ValueKind == JsonValueKind.Object && !items.TryGetProperty("$values", out values)) {
            return false;
        }
        if (values.ValueKind != JsonValueKind.Array) return false;
        foreach (var child in values.EnumerateArray()) {
            if (child.ValueKind == JsonValueKind.Object &&
                child.TryGetProperty("$type", out var t) && t.ValueKind == JsonValueKind.String &&
                IsGoTo(t.GetString() ?? string.Empty)) {
                return true;
            }
        }
        return false;
    }

    private static bool IsGoTo(string typeName) =>
        typeName.Contains(".SequenceItem.Telescope.SlewScopeToRaDec", System.StringComparison.Ordinal) ||
        typeName.Contains(".SequenceItem.Platesolving.CenterAndRotate", System.StringComparison.Ordinal);
}