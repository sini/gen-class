# gen-class — lib/gate.nix : the hard-fail byte gate (`gateCore`) + the PURE half of the two-tier
# STOP-on-diff counter policy (`compareCounters`), spec §2.4.
#
# THEORY. Gate-B / WHNF spine bound: a class-share claim is only ever authorised by BYTE equality
# between the core-applied CANDIDATE and the REAL member — never by the partition key (keys narrow,
# the gate decides, partition.nix). The gate compares the two canonical toJSON images directly and
# mints nothing (ADR-0034: a comparison mints nothing): builtins.toJSON emits attrset keys sorted, so
# the comparison is insertion-order-independent. Every toJSON over a caller value is guarded by
# `serialisable`, so a function-bearing operand is refused by name, catchably, instead of aborting
# the evaluator beyond `tryEval`. THE RELATION IS THE toJSON IMAGE: it conflates a coercible set with
# its string (`{ outPath = "X"; }` and `"X"` decide equal). ci/tests/gate.nix's coercion-seam cells
# pin that relation until den-hoag-4ihe7 rules which relation a substitution licence decides by.
# This API exposes NO gate-free
# reuse path (spec §2.4): there is no Merkle-id shortcut and no `...OrThrow` variant — `gateCore` always
# returns the decision as a RECORD, and the consumer / ci driver hard-fails on `gate == false`.
#
# TWO-TIER COUNTER POLICY (the pure half only; the harness — ×N reps, never-average, loud setup-eval
# failures — is lifted ci-side from the 7b driver). Documented BY REFERENCE, thresholds caller-
# supplied (hola ci/bench/MEASUREMENT.md §"Counter determinism"):
#   - EXACT (same-build): the deterministic counter set (nrPrimOpCalls / nrFunctionCalls /
#     nrOpUpdateValuesCopied + Core.digest; gateCore dropped its two digests) is bit-reproducible
#     for the SAME evaluator BUILD, so an equality gate is same-build-only.
#   - BAND (cross-build): a version STRING does not identify a build — Determinate vs CppNix both print
#     nix 2.34.7 yet differ by −8 on nrPrimOpCalls (~4e-7 relative). A relative band (±0.1% default)
#     swallows that build noise but not a real O(k²) blowup.
#   - gc.totalBytes / cpuTime are recorded-only and NEVER gated — the caller simply omits them from
#     `expected` / `actual`; this comparator gates exactly the counters it is handed.
#
# NAMING FENCE (spec §0): the public surface never uses `inject`; verbs are `gateCore` /
# `compareCounters`. The API stays FLAT (ci/tests/fence.nix walks top-level names).
{ prelude, serialisable }:
let
  inherit (prelude)
    all
    attrNames
    isAttrs
    length
    map
    ;
  inherit (builtins)
    toJSON
    ;

  isCore = x: isAttrs x && (x._type or null) == "gen-class/core";

  # The canonical byte image of a caller value, refused by name where toJSON would abort.
  json =
    what: v:
    if serialisable v then
      toJSON v
    else
      throw "gen-class: gateCore: ${what} must be toJSON-serialisable (it holds a function)";

  # coreParticipates : Core -> attrs -> bool — every key `core` CLAIMS to share via sharedKeys is
  # actually present in `candidate` carrying core's own value (toJSON-compared, the project's
  # structural-equality convention — mkCore's own `toJSON archProj.${k} == toJSON projections.${m}.${k}`).
  # This is what makes the SUPPLIED core participate in the decision: an ALIEN core (wrong projection,
  # wrong values) fails here even when candidate's image happens to equal real's for reasons that
  # have nothing to do with this core (the image-only gate authorised candidate≡real
  # regardless of the supplied core, weaker than the README's core-applied-candidate reading).
  coreParticipates =
    core: candidate:
    all (
      k:
      (candidate ? ${k})
      && json "candidate.${k}" candidate.${k} == json "core.values.${k}" core.values.${k}
    ) core.sharedKeys;

  # gateCore core { candidate; real; } -> { gate; coreCount; }. The
  # hard-fail byte gate: `gate` is true iff (a) `candidate` actually carries the SUPPLIED core's values
  # at every key core claims to share (coreParticipates — the core-applied half) AND (b) the
  # core-applied CANDIDATE is byte-identical to the REAL member (the image half). coreCount =
  # length core.sharedKeys — evidence of how many keys the core CLAIMED to share (informational; the
  # gate, not the count, is authority). RECORD ONLY, never throws on the outcome.
  # `core` FIRST, THEN ONE RECORD: the core is the
  # configuration the decision is asked under, so it is positional and first. `candidate` and `real`
  # are two artefacts of one sort, compared, with no natural order between them (R7(b), the owner's
  # `{ actual; expected; }`), so they stay one required record, named at the call site. That record
  # is a `prelude.door`, bound once here: a missing field is refused by name and catchably at its
  # application; an extra field is admitted (R5).
  gatePair = prelude.door {
    name = "gen-class.gateCore";
    required = [
      "candidate"
      "real"
    ];
    open = true;
  };
  gateCore =
    core:
    gatePair (
      { candidate, real, ... }:
      if !isCore core then
        throw "gen-class: gateCore: core must be a gen-class/core record"
      else
        {
          gate = coreParticipates core candidate && json "candidate" candidate == json "real" real;
          coreCount = length core.sharedKeys;
        }
    );

  # Relative delta = |actual − expected| / max(|expected|, 1). The max guard keeps a ZERO baseline
  # well-defined (any nonzero drift from zero exceeds any sub-unit band) without a magic sentinel;
  # for a real counter (|expected| ≥ 1) it is the plain relative delta. `1.0 *` forces FLOAT division
  # (Nix `/` on two ints truncates — 8 / 20000000 would be 0, not 4e-7).
  absNum = x: if x < 0 then -x else x;
  relDelta =
    exp: act:
    let
      d = absNum (act - exp);
      denom = absNum exp;
    in
    1.0 * d / (if denom < 1 then 1 else denom);

  # compareCounters mode { expected; actual; } -> { pass; verdicts; }. `mode` is "exact" (same-build
  # equality) or { band = <float>; } (cross-build relative tolerance). Per-counter verdict records
  # { counter; expected; actual; delta; pass; } over the (identical) counter sets, sorted by name;
  # overall `pass` = all verdicts pass. `delta` is the relative delta (informational in exact mode).
  # `mode` FIRST, THEN ONE RECORD: the mode is configuration and
  # positional; `expected` and `actual` are the owner's own R7(b) pair — one sort, no natural order —
  # so they stay one required record, a `prelude.door` bound once here (missing field refused by
  # name, catchably; extra admitted, R5).
  countersPair = prelude.door {
    name = "gen-class.compareCounters";
    required = [
      "expected"
      "actual"
    ];
    open = true;
  };
  compareCounters =
    mode:
    countersPair (
      { expected, actual, ... }:
      let
        isExact = mode == "exact";
        isBand = isAttrs mode && mode ? band;
        band = if isBand then mode.band else null;
        verdictFor =
          c:
          let
            exp = expected.${c};
            act = actual.${c};
            d = relDelta exp act;
          in
          {
            counter = c;
            expected = exp;
            actual = act;
            delta = d;
            pass = if isExact then act == exp else d <= band;
          };
        verdicts = map verdictFor (attrNames expected);
      in
      if !isExact && !isBand then
        throw "gen-class: compareCounters: mode must be \"exact\" or { band = <float>; } (got ${toJSON mode})"
      else if attrNames expected != attrNames actual then
        throw "gen-class: compareCounters: expected and actual must share one counter set (${toJSON (attrNames expected)} vs ${toJSON (attrNames actual)})"
      else
        {
          inherit verdicts;
          pass = all (v: v.pass) verdicts;
        }
    );
in
{
  inherit gateCore compareCounters;
}
