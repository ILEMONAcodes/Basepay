# CI dependency and compiler pins

## What we built

Aligned BasePay's Git submodule commits with the releases already recorded in `foundry.lock`.
OpenZeppelin Contracts v5.7.0 supplies an ERC721 compatible with Solidity 0.8.24.
The Forge build can now get past the reported pragma error using the existing compiler pin.

## Configuration tour

1. `foundry.toml` pins Solidity 0.8.24. Forge uses that compiler for BasePay and its imported Solidity files.
2. `foundry.lock` records release revisions for OpenZeppelin Contracts and forge-std.
3. Git stores a commit pointer for each directory under `lib/`. The CI workflow checks out those pointers recursively. The previous OpenZeppelin pointer selected an ERC721 that declared `^0.8.31`, even though the lockfile listed a compatible release.
4. `via_ir = true` tells Solidity to compile via an intermediate representation. This gives the optimizer more ways to handle functions that use many stack slots. `optimizer = true` reduces the compiled bytecode so the size check can enforce the EVM's deployment limit.

## Glossary

- **Pragma** specifies which compiler versions a Solidity source file accepts. `^0.8.31` accepts 0.8.31 through versions below 0.9.0.
- **Gitlink** is the parent repository's recorded commit for a submodule.
- **Lockfile** records the intended dependency versions and their exact revisions.
- **Runtime bytecode** is the compiled code the EVM stores at the contract's address after deployment.

## Break it

In a throwaway copy, run `forge build --use 0.8.23` with the pinned submodules. If Forge can install that compiler, it will reject sources that require `^0.8.24`. Run `forge build` to return to the project's configured compiler.

## Security

OpenZeppelin code becomes part of the contracts BasePay builds. Reviewing an exact submodule revision gives reviewers a specific dependency source to inspect. A changed dependency pointer deserves review even when every BasePay Solidity file stays the same.

## Checkpoint

1. Why can Solidity 0.8.24 compile a file with `^0.8.24` but fail on one with `^0.8.31`?
2. If `foundry.lock` lists one revision and the Git submodule pointer names another, which revision does recursive Git checkout use?
3. Why review a submodule pointer change when BasePay's own Solidity source stays the same?

<details>
<summary>Answers</summary>

1. The caret range includes its lower bound and compatible higher versions. The compiler is below the second lower bound.
2. Recursive Git checkout uses the submodule commit recorded in the parent repository.
3. Imported dependency code affects the bytecode that will run on-chain.

</details>
