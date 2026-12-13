# Gate suite (plan Task 5): the hard-fail byte gate + the pure half of the two-tier STOP-on-diff
# counter policy (spec §2.4). Two verb groups:
#   gate-core     — gateCore: passes on THE reconstruction identity (both corpus shapes, every
#                   member); TEETH — a corrupted core value ⇒ gate false; coreCount; the record's
#                   names; the coercion seam (today's relation, pinned); a lambda operand refused
#                   catchably (its message is on ci/tests-error.nix).
#   compare-*     — compareCounters: exact catches ±1; band swallows the −8-on-20M build drift but
#                   FAILS a real 2× regression; mixed per-counter verdicts ⇒ overall fail.
# nix-unit compares expr == expected. `nixpkgsLib` unused here; `lib` only for `length`.
{
  lib,
  genClass,
  ...
}:
let
  inherit (genClass)
    mkClass
    mkCore
    mkCoreRecord
    applyCoreMerge
    gateCore
    compareCounters
    ;
  corpus = import ./_fixtures/corpus.nix { inherit lib; };

  # ── cores over the corpus (archetype = mkClass's deterministic default) ──
  agentClass = mkClass { } "agent" corpus.agents.members;
  heteroClass = mkClass { } "host" corpus.hetero.members;
  agentCore = mkCore {
    class = agentClass;
    inherit (corpus.agents) projection projections;
  };
  heteroCore = mkCore {
    class = heteroClass;
    inherit (corpus.hetero) projection projections;
  };

  # THE reconstruction identity, gated: candidate = applyCoreMerge (core, member); real = member. The
  # oracle rebuilds the member byte-identically ⇒ images match ⇒ gate true. Run over every member.
  gateMember =
    core: projections: m:
    gateCore core {
      candidate = applyCoreMerge core (projections.${m});
      real = projections.${m};
    };

  # TEETH: a corrupted core (one shared value tampered) reconstructs a member that DIFFERS from the
  # real one ⇒ gate false. `agentCore` shares opt00 = "shared-opt00"; poison it.
  corruptedAgentCore = agentCore // {
    values = agentCore.values // {
      opt00 = "CORRUPTED";
    };
  };
  teethGate = gateCore corruptedAgentCore {
    candidate = applyCoreMerge corruptedAgentCore (corpus.agents.projections."agent-0");
    real = corpus.agents.projections."agent-0";
  };

  # ALIEN-CORE TEETH: heteroCore (projection "host.opts", 19 h00..h18 keys/values)
  # supplied as `core` against an HONEST agent identity pair (candidate = real = agent-0's own
  # projection, no reconstruction at all) — candidate's image equals real's trivially, but heteroCore's
  # sharedKeys never appear in the agent projection, so the supplied core never PARTICIPATED in
  # producing candidate. Pre-fix this still gated true (digest-only); post-fix it must gate false.
  alienCoreGate = gateCore heteroCore {
    candidate = corpus.agents.projections."agent-0";
    real = corpus.agents.projections."agent-0";
  };
  # GREEN TWIN: the HONEST agentCore over the same direct-identity shape (no applyCoreMerge either) —
  # agent-0's own copy of the shared keys already equals agentCore.values by construction (the oracle's
  # byte-identical intersection), so the correct core participates and the images match ⇒ gate true.
  honestCoreGate = gateCore agentCore {
    candidate = corpus.agents.projections."agent-0";
    real = corpus.agents.projections."agent-0";
  };

  # THE COERCION SEAM (den-hoag-47cn spec gate F2). The gate's relation is the toJSON image, which
  # renders a coercible set as its string: `{ outPath = "X"; }` and `"X"` have one image. These two
  # pairs PIN TODAY'S RELATION until den-hoag-4ihe7 rules which relation a substitution licence
  # decides by; under Nix `==` both gate false. `seamImage` meets the seam on the candidate-vs-real
  # half, `seamParticipates` on the core-vs-candidate half (coreParticipates).
  seamCore = mkCoreRecord {
    class = agentClass;
    projection = "p";
    sharedKeys = [ "k" ];
    values.k.outPath = "X";
  };
  seamImage = gateCore seamCore {
    candidate.k.outPath = "X";
    real.k = "X";
  };
  seamParticipates = gateCore seamCore {
    candidate.k = "X";
    real.k = "X";
  };

  # A function anywhere in an operand: toJSON would abort beyond `tryEval`; the gate refuses it by
  # name instead, on either operand and on the core-participation half (messages: ci/tests-error.nix).
  agent0 = corpus.agents.projections."agent-0";
  refusedGate = pair: !(builtins.tryEval (gateCore agentCore pair).gate).success;

  # ── compareCounters fixtures (the two-tier policy's pure half) ──
  # exact: identical ⇒ pass; off-by-one ⇒ fail (same-build determinism, no tolerance).
  exactPass = compareCounters "exact" {
    expected = {
      nrPrimOpCalls = 100;
    };
    actual = {
      nrPrimOpCalls = 100;
    };
  };
  exactOffByOne = compareCounters "exact" {
    expected = {
      nrPrimOpCalls = 100;
    };
    actual = {
      nrPrimOpCalls = 101;
    };
  };

  # band: the Determinate-vs-CppNix −8-on-20M build drift (~4e-7 relative) is INSIDE ±0.1% ⇒ pass.
  bandTinyDrift = compareCounters { band = 0.001; } {
    expected = {
      nrPrimOpCalls = 20000000;
    };
    actual = {
      nrPrimOpCalls = 19999992;
    }; # −8
  };
  # band: a real 2× blowup (relative delta 1.0) is OUTSIDE the band ⇒ fail (the O(k²) regression).
  bandRegression =
    compareCounters
      {
        band = 0.001;
      }
      {
        expected = {
          nrPrimOpCalls = 1000000;
        };
        actual = {
          nrPrimOpCalls = 2000000;
        };
      };
  # mixed: one counter drifts within band (pass), one doubles (fail) ⇒ overall fail; per-counter split.
  bandMixed = compareCounters { band = 0.001; } {
    expected = {
      a = 1000000;
      b = 500000;
    };
    actual = {
      a = 999999; # −1, within band
      b = 1000000; # 2×, outside band
    };
  };
in
{
  # ══ gateCore — reconstruction identity, teeth, coreCount ═════════════════════
  flake.tests.gate-core = {
    # THE identity gate: every agent member reconstructs byte-identically ⇒ gate true.
    test-gate-passes-agents = {
      expr = builtins.all (
        m: (gateMember agentCore corpus.agents.projections m).gate
      ) corpus.agents.members;
      expected = true;
    };
    # ...and every hetero member (the 76%-shared pair): axis keys carry the divergence, gate still true.
    test-gate-passes-hetero = {
      expr = builtins.all (
        m: (gateMember heteroCore corpus.hetero.projections m).gate
      ) corpus.hetero.members;
      expected = true;
    };
    # The record publishes the decision and the evidence count, and no digest: a comparison mints
    # nothing (ADR-0034).
    test-gate-record-names = {
      expr = builtins.attrNames (gateMember agentCore corpus.agents.projections "agent-3");
      expected = [
        "coreCount"
        "gate"
      ];
    };
    # coreCount = length core.sharedKeys (evidence: the 40-key agent core, 19-key hetero core).
    test-gate-coreCount-agents = {
      expr = (gateMember agentCore corpus.agents.projections "agent-0").coreCount;
      expected = 40;
    };
    test-gate-coreCount-hetero = {
      expr = (gateMember heteroCore corpus.hetero.projections "blade").coreCount;
      expected = 19;
    };

    # TEETH: a corrupted core value ⇒ gate FALSE.
    test-gate-teeth-corrupt-fails = {
      expr = teethGate.gate;
      expected = false;
    };

    # ALIEN-CORE TEETH: a core from a DIFFERENT class/projection, over an honest image-equal
    # candidate/real pair (one value, handed twice) ⇒ gate FALSE: the supplied core never participated
    # (this is the case the image-only comparison missed).
    test-gate-alien-core-fails = {
      expr = alienCoreGate.gate;
      expected = false;
    };
    # GREEN TWIN: the honest core over the same direct-identity shape still gates true — the fix does
    # not demand reconstruction via applyCoreMerge, only that the supplied core's values actually match
    # what's in candidate at its own claimed keys.
    test-gate-honest-core-direct-identity-passes = {
      expr = honestCoreGate.gate;
      expected = true;
    };

    # THE COERCION SEAM, today's relation pinned (see `seamCore`): both halves decide by the toJSON
    # image, so the coercible set and its string gate TRUE. The Nix `==` mutant turns each one false.
    test-gate-coercion-seam-candidate-vs-real = {
      expr = seamImage.gate;
      expected = true;
    };
    test-gate-coercion-seam-core-participates = {
      expr = seamParticipates.gate;
      expected = true;
    };

    # A lambda in either operand, or at a shared key, is refused catchably rather than aborting.
    test-gate-lambda-candidate-refused-catchably = {
      expr = refusedGate {
        candidate = agent0 // {
          spool = _: "linen";
        };
        real = agent0;
      };
      expected = true;
    };
    test-gate-lambda-real-refused-catchably = {
      expr = refusedGate {
        candidate = agent0;
        real = agent0 // {
          spool = [ (_: "linen") ];
        };
      };
      expected = true;
    };
    test-gate-lambda-shared-key-refused-catchably = {
      expr = refusedGate {
        candidate = agent0 // {
          opt00 = _: "shared-opt00";
        };
        real = agent0;
      };
      expected = true;
    };
  };

  # ══ compareCounters — the two-tier policy (exact same-build / band cross-build) ═
  flake.tests.compare-counters = {
    # exact: identical ⇒ overall pass; a single off-by-one ⇒ fail (same-build has no tolerance).
    test-exact-identical-passes = {
      expr = exactPass.pass;
      expected = true;
    };
    test-exact-off-by-one-fails = {
      expr = exactOffByOne.pass;
      expected = false;
    };

    # band: the −8-on-20M build drift PASSES (relative delta strictly between 0 and the band).
    test-band-tiny-drift-passes = {
      expr = bandTinyDrift.pass;
      expected = true;
    };
    test-band-tiny-drift-delta-within-band = {
      expr =
        let
          d = (builtins.head bandTinyDrift.verdicts).delta;
        in
        d > 0.0 && d < 0.001;
      expected = true;
    };
    # band: a real 2× regression FAILS (relative delta 1.0 ≫ 0.001).
    test-band-regression-fails = {
      expr = bandRegression.pass;
      expected = false;
    };

    # MIXED per-counter verdicts: `a` within band (pass), `b` doubled (fail) ⇒ overall fail, and the
    # per-counter split is exactly [ a=pass, b=fail ] (verdicts are sorted by counter name).
    test-mixed-overall-fails = {
      expr = bandMixed.pass;
      expected = false;
    };
    test-mixed-per-counter-split = {
      expr = builtins.map (v: {
        inherit (v) counter pass;
      }) bandMixed.verdicts;
      expected = [
        {
          counter = "a";
          pass = true;
        }
        {
          counter = "b";
          pass = false;
        }
      ];
    };
  };
}
