# Standalone (non-flake) entry. Flake consumers should use the `.lib` output.
#
# THREE CHANNELS, ONE PRECEDENCE, AND NONE OF THEM IS A PROBE. A named formal per dependency wins;
# the `inputs` bag is next, tested by attrset membership so a supplied-but-throwing value throws as
# ITSELF rather than falling back; the default is resolved from `./flake.lock`, read as local
# data.
# An argument this root does not declare is refused by name through the shared check
# (`prelude.checkOptions`), catchably and before any other dependency is forced: loud, never a
# silent drop. The accepted set is the root's own formals (`functionArgs entry`), so it cannot
# drift from them. The check reaches top-level names only: the `inputs` bag is open, so a bag key
# naming no dependency is not refused and that dependency keeps its default.
#
# THE PIN SOURCE IS THE ROOT `flake.lock`, NOT `ci/flake.lock` (owner-ruled Arm A, 2026-09-16).
# gen-prelude and gen-merge are both declared root flake inputs, so both are
# root inputs of the root lock and both paths below are one segment long — the ci lock is the test
# graph's own pin source and is no longer read by this file.
#
# `merge` IS AN ORDINARY FORMAL, RESOLVED THE SAME THREE-CHANNEL WAY AS `prelude` — no longer
# `merge ? null` (owner-ruled arm A, 2026-09-15). §4.2's landing widens the lock edge the 2026-09-15
# ruling found already free: `gen-merge` is now a root input of THIS pin source, declared for
# exactly this member, where before it rode along inside `ci/flake.lock`'s own tier-2 wiring. A
# caller who wants the tier-1 (merge-free) surface passes `merge = null` explicitly — the named
# formal wins, so nothing is fetched for it. A caller who supplies nothing now gets the tier-2
# surface instead (`applyCoreFixed` live rather than throwing), because that is what "resolved from
# the root lock" means for this formal, uniformly with every other one.
#
# `src` AND `dep` ARE FORMALS, NOT `let` BINDINGS, AND THAT IS THE INJECTABLE RESOLVER SEAM — the
# one channel a cell can close. `src` is the only expression here that fetches; everything else
# reads the lock as data. A caller supplying `src = segs: throw "…"` therefore makes fetching
# IMPOSSIBLE for that application rather than merely absent, which is what `ci/tests/entry.nix`
# rests on. A `dep` bound in the `let` below would close over the `let`'s `src`, so the override
# would silently do nothing and the shim would fetch anyway, at rc 0.
#
# The `let` is OUTSIDE the lambda because a formal's default is evaluated in the FORMAL scope, which
# does not see a `let` in the body.
let
  lock = builtins.fromJSON (builtins.readFile ./flake.lock);
  # A direct edge IS the node key; a `follows` value is a PATH resolved segment by segment from this
  # lock's own root. Never by indexing `lock.nodes.<label>` — a last-segment shortcut reads a
  # different node, and this repository's own ci lock is one where `gen-prelude`'s own NODE KEY
  # (`gen-prelude_3`) differs from the literal label `gen-prelude`, so that shortcut would read a
  # different revision here specifically, not a theoretical risk. IT TAKES ITS LOCK AS AN ARGUMENT
  # SO THAT THE ENTRY CELL CAN DRIVE THIS EXACT BINDING ON A FIXTURE WHERE THE TWO RULES DISAGREE BY
  # CONSTRUCTION; a resolver closed over this library's own lock could only ever be compared against
  # a second copy of itself. This is the ONE declaration of the rule in this library —
  # `ci/tests/entry.nix` reads this binding through the record the body hands `wire`, instead of
  # transcribing the fold a second time.
  resolve =
    lock:
    let
      following =
        node: inp:
        let
          v = (lock.nodes.${node}.inputs or { }).${inp};
        in
        if builtins.isString v then v else builtins.foldl' following lock.root v;
    in
    segs: builtins.foldl' following lock.root segs;
  # `fetch` IS THE SHIM'S WHOLE PATH-TO-STORE-PATH CONCERN, AND IT LEAVES THROUGH `wire`'s RECORD:
  # the resolver above, `node` (that resolver on this lock) and `locked` (a node's store path), so the
  # entry cells drive these exact bindings rather than a transcription of them.
  fetch = {
    inherit resolve;
    node = resolve lock;
    # A locked node's store path through the FIXED-OUTPUT form: once that path is valid, Nix returns it
    # without consulting its tarball cache. In a READ-WRITE evaluation `builtins.path` makes it valid:
    # upstream Nix, and Determinate with lazy trees on, leave a bare `fetchTarball` result unregistered,
    # so after `tarball-ttl` they re-check the URL on every eval (den #808). The fetch's own result is
    # what is returned: a read-only evaluation (`nix-instantiate --eval`) registers nothing, and
    # Determinate refuses to read the unregistered path `builtins.path` names there. `github` only, over
    # its exact key set; anything else refuses by name rather than falling back to `fetchTree`.
    locked =
      locked:
      if
        builtins.attrNames locked == [
          "lastModified"
          "narHash"
          "owner"
          "repo"
          "rev"
          "type"
        ]
        && locked.type == "github"
      then
        let
          tarball = builtins.fetchTarball {
            url = "https://github.com/${locked.owner}/${locked.repo}/archive/${locked.rev}.tar.gz";
            sha256 = locked.narHash;
          };
        in
        builtins.seq (builtins.path {
          name = "source";
          sha256 = locked.narHash;
          path = tarball;
        }) tarball
      else
        throw "gen-class: a locked node of type `${toString (locked.type or null)}` with attributes ${toString (builtins.attrNames locked)} has no fixed-output form here; refusing rather than falling back to fetchTree";
  };
  accepted = builtins.attrNames (builtins.functionArgs entry);
  entry =
    {
      inputs ? { },
      src ? segs: fetch.locked lock.nodes.${fetch.node segs}.locked,
      # Arity dispatch, because a dependency's root is a function at a shim'd library and a bare value
      # at a leaf, and neither `import p` nor `import p { }` is total over both.
      dep ?
        segs:
        let
          v = import (src segs);
        in
        if builtins.isFunction v then v { } else v,
      # `wire` IS THE THIRD SEAM, AND IT IS THE ONLY WAY ANYTHING LEAVES THIS FILE. Nix publishes
      # WHETHER a formal has a default and never WHAT it is, and a formal is an INPUT channel that
      # cannot carry a value outward at all — so the only place a formal NAME and its resolved PATH are
      # both in scope is this file's argument TO `wire`, and `fetch` leaves by that same argument
      # rather than by a fourth formal. What `./lib` actually receives is a different question: `wire`
      # RECEIVES `{ deps, fetch, lock }`, and passes on whatever it chooses to — here `deps` and nothing
      # else, but only because the default below reads `{ deps, fetch, lock }: import ./lib deps,`. A cell
      # injecting `dep = segs: segs` alongside `wire = args: args` reads this shim's own formal-to-path
      # map AND its own resolver directly, with nothing fetched, no path restated and no fold
      # transcribed. The record destructures with no `...`, so a drifted body shape is loud at the
      # default.
      # Adding `wire` was a widening and broke no caller: the root's check accepts every formal
      # the root declares, and no caller passes one it does not.
      wire ?
        {
          deps,
          fetch,
          lock,
        }:
        import ./lib deps,
      prelude ? inputs.gen-prelude or (dep [ "gen-prelude" ]),
      merge ? inputs.gen-merge or (dep [ "gen-merge" ]),
      ...
    }@args:
    # THE CHECK RUNS FIRST, with this root's own resolved `prelude`, so an unknown argument is refused
    # before `forced` resolves or fetches any other dependency.
    builtins.seq (prelude.checkOptions "gen-class" accepted args) (
      # THE BODY IS EAGER, AND THAT IS WHAT MAKES THE ENTRY CELL TOTAL RATHER THAN PARTIAL. `forced` forces
      # every wired dependency to WHNF before `./lib` sees it, so a default that cannot resolve is loud AT
      # THE BOUNDARY rather than wherever a consumer first reaches an attribute. Without it a force of this
      # root reaches none of its dependency paths: the body's own return value is already an attrset shell
      # in WHNF (`import ./lib deps` resolves to `lib/default.nix`'s outer `{ ... }`), so `builtins.seq` of
      # it never enters the lambda that binds `prelude`/`merge`, and `builtins.deepSeq` on the flake's
      # exported surface cannot make up the difference either — it does not enter a lambda, and the
      # standalone path is not wrapped in it at all. With the eager body a WHNF force of the root reaches
      # both, whatever the published surface's shape.
      #
      # THE FORCE STOPS AT WHNF DELIBERATELY: `builtins.seq` of an attrset does not force its members, so
      # this reaches each dependency's root VALUE and never a member of it. A library that deliberately
      # refuses to build some member is therefore not an exception to it.
      let
        deps = { inherit prelude merge; };
        forced = builtins.deepSeq (builtins.mapAttrs (_: builtins.typeOf) deps) null;
      in
      builtins.seq forced (wire {
        inherit deps fetch lock;
      })
    );
in
entry
