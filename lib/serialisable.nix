# gen-class — lib/serialisable.nix : the one internal predicate every `toJSON` over a caller value is
# guarded by (the apply oracle and the class-share gate). Not re-exported: `lib/default.nix` keeps it
# out of the public surface.
#
# Whether `toJSON v` returns rather than aborts: a function anywhere toJSON walks is an evaluator
# error that escapes `tryEval`. Mirrors toJSON's own walk — `__toString` first, then `outPath` —
# so its function test is the BUILTIN one: a functor is an attrset to `toJSON`, and one carrying
# `__toString` serialises (gen-prelude's `isFunction` is nixpkgs' functor-aware reader).
{ prelude }:
let
  inherit (prelude)
    all
    attrValues
    isAttrs
    isList
    ;
  serialisable =
    v:
    if builtins.isFunction v then
      false
    else if isAttrs v then
      v ? __toString || (if v ? outPath then serialisable v.outPath else all serialisable (attrValues v))
    else if isList v then
      all serialisable v
    else
      true;
in
serialisable
