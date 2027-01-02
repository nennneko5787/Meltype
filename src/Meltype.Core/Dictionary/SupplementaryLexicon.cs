// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

using System.Collections.Immutable;
using System.Text.Json.Serialization;

namespace Meltype.Dictionary;

/// <summary>iOS の辞書 (UILexicon: よく使う項目の置換・連絡先の名前・共通の語) の 1 語。Input は利用者が打つ語、Text は候補に出す語。</summary>
internal sealed record SupplementaryLexiconEntry(string Input, string Text);

/// <summary>iOS の辞書から送られた語を、打った語の前方一致で候補に出す。送られるたびに丸ごと置き換える。</summary>
internal sealed class SupplementaryLexicon
{
    private const int MaxCandidates = 8;

    private sealed record Entry(string InputLower, string TextLower, string Text);

    private sealed record Snapshot(ImmutableArray<Entry> Entries, ImmutableDictionary<char, ImmutableArray<Entry>> ByInitial);

    private Snapshot _snapshot = new([], ImmutableDictionary<char, ImmutableArray<Entry>>.Empty);

    public void Replace(IEnumerable<SupplementaryLexiconEntry> entries)
    {
        var list = new List<Entry>();
        var seen = new HashSet<(string, string)>();
        foreach (var entry in entries)
        {
            var input = entry.Input.Trim();
            var text = entry.Text.Trim();
            if (input.Length == 0 || text.Length == 0 || !seen.Add((input, text))) continue;
            list.Add(new Entry(input.ToLowerInvariant(), text.ToLowerInvariant(), text));
        }
        var array = list.ToArray();
        var buckets = new Dictionary<char, List<Entry>>();
        foreach (var entry in array)
        {
            AddBucket(buckets, entry.InputLower[0], entry);
            var textInitial = entry.TextLower[0];
            if (textInitial != entry.InputLower[0]) AddBucket(buckets, textInitial, entry);
        }
        var byInitial = buckets.ToImmutableDictionary(pair => pair.Key, pair => pair.Value.ToImmutableArray());
        System.Threading.Volatile.Write(ref _snapshot, new Snapshot([.. array], byInitial));
    }

    private static void AddBucket(Dictionary<char, List<Entry>> buckets, char initial, Entry entry)
    {
        if (!buckets.TryGetValue(initial, out var bucket)) buckets[initial] = bucket = [];
        bucket.Add(entry);
    }

    /// <summary>typed と前方一致する語の Text。完全一致を先に、送られた順に最大 <see cref="MaxCandidates"/> 件返す。</summary>
    public IReadOnlyList<string> Lookup(string typed)
    {
        var key = typed.Trim().ToLowerInvariant();
        if (key.Length == 0) return [];
        var snapshot = System.Threading.Volatile.Read(ref _snapshot);
        if (!snapshot.ByInitial.TryGetValue(key[0], out var bucket)) return [];
        var exact = new List<string>();
        var prefix = new List<string>();
        foreach (var entry in bucket)
        {
            var matchInput = entry.InputLower.StartsWith(key, StringComparison.Ordinal);
            var matchText = entry.TextLower.StartsWith(key, StringComparison.Ordinal);
            if (!matchInput && !matchText) continue;
            var isExact = entry.InputLower == key || entry.TextLower == key;
            var target = isExact ? exact : prefix;
            if (!target.Contains(entry.Text)) target.Add(entry.Text);
        }
        var result = new List<string>(MaxCandidates);
        foreach (var text in exact.Concat(prefix))
        {
            if (!result.Contains(text)) result.Add(text);
            if (result.Count == MaxCandidates) break;
        }
        return result;
    }
}

/// <summary>iOS の辞書 (UILexicon) を Core に渡す JSON (<see cref="Meltype.Ime.MeltypeRuntime.SetSupplementaryLexicon"/>)。</summary>
internal sealed record SupplementaryLexiconPayload(List<SupplementaryLexiconEntry> Entries);

[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase)]
[JsonSerializable(typeof(SupplementaryLexiconPayload))]
internal sealed partial class SupplementaryLexiconJsonContext : JsonSerializerContext;
