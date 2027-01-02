// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors

using Meltype.Conversion;
using Meltype.Notation;

namespace Meltype.Composition;

/// <summary>打っている間に出す文節の候補 (Android のキーボードの候補の列): 見えているライブ変換の文節に、変換エンジンの候補を足す。</summary>
internal static class TypingCandidates
{
    /// <summary>
    /// 入力中に予測の候補の後ろに並べる、最後の日本語文節の候補の変換 (<see cref="BuildTypingConversion"/>)。
    /// 表示するときに作って入力に残し (<see cref="CompositionInput.ShownTypingCandidates"/>)、タップではそれを使う。Tab で予測の候補を選んでいる間は出さない。
    /// </summary>
    internal static Conversion? TypingConversion(CompositionInput input, CompositionEnv env)
    {
        if (!env.ShowTypingCandidates || !env.LateResults || !env.Settings.LiveConversion || input.Text.Mode != DisplayMode.Auto ||
            input.Reconversion is not null || input.Text.HasTail || CompositionPredictions.SelectedPrediction(input) is not null) return null;
        return TypingCandidates.BuildTypingConversion(input, env);
    }

    /// <summary>
    /// 入力中に出す、最後の日本語文節 (無ければ最後の英字の文節) の候補の変換。表示と同じライブ変換の文節をそのまま文節にするので、タップで確定する文字は表示と同じになる。
    /// 候補は、その文節と一緒に届いた変換エンジンの候補と辞書の語、打った英字、全角・半角のカタカナ、英語表記。
    /// 英語や記号だけの文節は飛ばす。最後の日本語文節の答えがまだ無い (入力途中の子音・変換待ち・1 拍) 間は、前の文節に戻らず null。
    /// </summary>
    internal static Conversion? BuildTypingConversion(CompositionInput input, CompositionEnv env)
    {
        // フロントに見せるのは確定するときの形 (SessionResult.ForFront)。入力途中の子音 (k) は確定の形でも残る
        var shown = LiveConversion.AutoClauses(input.Text, env, final: true);
        if (shown.Any(c => c is TypingClause.Japanese { Pending.Length: > 0 })) return null;
        var clauses = new List<Clause>(shown.Count);
        var isProtected = new bool[shown.Count];
        for (var i = 0; i < shown.Count; i++)
        {
            if (ToClause(env, shown[i], out var protectedClause) is not { } clause) return null;
            clauses.Add(clause);
            isProtected[i] = protectedClause;
        }
        // 打った記号の形は、表示と同じく並び全体で決める
        clauses = EngineClauses.WithSymbolWidths(input.Text, env, clauses);
        var selected = Select(clauses, isProtected);
        if (selected < 0) return null;
        switch (clauses[selected])
        {
            case Clause.Japanese japanese:
                if (japanese.EngineCandidates is null) return null;
                clauses[selected] = EnrichJapanese(input, env, clauses, selected, japanese);
                var conversion = new Conversion(clauses, ConversionTrigger.Other, preferJapanese: false, selected);
                conversion = CandidateChoice.Expand(env, conversion, conversion.SelectedClause);
                return conversion.SelectedClause.Candidates.Count > 1 ? conversion : null;
            case Clause.English english:
                clauses[selected] = EnrichEnglish(env, english);
                var result = new Conversion(clauses, ConversionTrigger.Other, preferJapanese: false, selected);
                return result.SelectedClause.Candidates.Count > 1 ? result : null;
            default:
                return null;
        }
    }

    private static Clause? ToClause(CompositionEnv env, TypingClause typing, out bool isProtected)
    {
        isProtected = false;
        switch (typing)
        {
            // 変換したときの文節のまま (敬語の候補を覚えない印など) にし、最初の候補を表示の文字にする。
            // 英字をかなにした答え (iPhone → アイフォン) は EngineAnswer を外し、英字の候補は残す
            case TypingClause.Converted { Clause: { } live } converted:
                return live with
                {
                    Built = ClauseCandidates.Distinct([converted.Text, .. live.Built]),
                    EngineAnswer = converted.Engine,
                    Zenzai = converted.Engine is null ? null : live.Zenzai,
                };
            case TypingClause.Converted converted:
                return new Clause.Japanese(converted.Reading, [converted.Text]) { EngineAnswer = converted.Engine };
            case TypingClause.Kana kana:
                return new Clause.Japanese(kana.Reading, [kana.Reading]);
            // 後ろに未確定で残すときは、打ったままの英字 (github) で入力に戻す
            case TypingClause.Typed typed:
                isProtected = typed.Span.Kind == SpanKind.Protected;
                return new Clause.English(typed.Raw ?? typed.Span.Text, [typed.Span.Text])
                {
                    Raw = typed.Raw,
                    RomajiKana = ClauseCandidates.RomajiReading(env, typed.Raw ?? typed.Span.Text),
                };
            // 形を選んだ入力 (F6〜F10)・打ったまま見せる入力には出さない
            default:
                return null;
        }
    }

    /// <summary>候補を出す文節: 最後の日本語の文節 (英字を含む文節は除く)、無ければ保護されていない最後の英字の文節。</summary>
    private static int Select(List<Clause> clauses, bool[] isProtected)
    {
        var selected = clauses.FindLastIndex(c => c is Clause.Japanese japanese && HasLetterOrDigit(japanese.Reading, skipLong: true));
        if (selected >= 0) return selected;
        for (var i = clauses.Count - 1; i >= 0; i--)
        {
            if (!isProtected[i] && clauses[i] is Clause.English english && HasLetterOrDigit(english.Reading, skipLong: false)) return i;
        }
        return -1;
    }

    private static bool HasLetterOrDigit(string reading, bool skipLong)
    {
        for (var i = 0; i < reading.Length; i++)
        {
            var c = reading[i];
            if (char.IsLetterOrDigit(c) && !(skipLong && c == 'ー')) return true;
        }
        return false;
    }

    private static Clause.Japanese EnrichJapanese(CompositionInput input, CompositionEnv env, List<Clause> clauses, int selected, Clause.Japanese japanese)
    {
        var enriched = japanese with { Built = ClauseCandidates.Distinct([.. japanese.Built, .. ClauseCandidates.CandidateList(env, japanese.Reading, japanese.First, standalone: japanese.EngineAnswer)]) };
        // 打った英字・全角の英字・英訳も、Space で変換したときと同じく候補に足す
        if (enriched.Raw is null && RawForClause(input, env, clauses, selected) is { } raw) enriched = enriched with { Raw = raw };
        return ClauseCandidates.WithTypedCandidates(input.Text, env, enriched) is Clause.Japanese added ? added : enriched;
    }

    private static Clause.English EnrichEnglish(CompositionEnv env, Clause.English english)
    {
        // 英字のままの文節にも、全角・半角のカタカナと英語表記を候補に出す (apple → アップル・ｱｯﾌﾟﾙ)
        var raw = english.Raw ?? english.Reading;
        var reading = english.Kana ?? ClauseCandidates.RomajiReading(env, raw);
        var romaji = reading is null ? [] : ClauseCandidates.CandidateList(env, reading, null, null);
        var katakana = ClauseCandidates.KatakanaSpellings(env, raw);
        var built = ClauseCandidates.Distinct([english.First, .. ClauseCandidates.EnglishCandidates(env, raw, english.First), .. romaji, .. katakana]);
        return english with { Built = built, Raw = raw, RomajiKana = reading, NotLearned = english.NotLearned.Union(katakana) };
    }

    /// <summary>clauses[selected] の打った英字 (aifon → あいふぉん の aifon)。読みが打ったローマ字と合わなければ null。</summary>
    private static string? RawForClause(CompositionInput input, CompositionEnv env, List<Clause> clauses, int selected)
    {
        var kanas = new List<string>(clauses.Count);
        foreach (var clause in clauses)
        {
            if (clause is Clause.Japanese japanese) kanas.Add(japanese.Reading);
            else if (clause.IsEnglish && clause.Kana is { } kana) kanas.Add(kana);
            else return null;
        }
        var raws = TypedText.Of(input.Text, env).RawForKanas(kanas);
        return selected < raws.Count ? raws[selected] : null;
    }
}
