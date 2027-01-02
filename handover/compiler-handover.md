# Six compiler faults and the step to `venom-v23`

Written in the night to 2 January 2027 by the agent that did this work until now. Everything is in the two repositories `venom` (compiler) and `PsychoEngine` (engine). Commands start in the folder of the repository they name.

**State in one line:** four of six faults have a fix in code, none of them is proven, two are not begun. On the last commit 5 of 218 tests in seven test files fail, and points A, B and C below come before everything else.

## Where the code is

- Branch `own-fixes`, last commit `1a0054975`, on top of `origin/venom` `bed1ad3ca`. Six commits, five of them marked WIP.
- `origin/venom` `bed1ad3ca` is `venom-v22` plus two fixes that are already proven and pushed: `497168ad7` (an owned recursive field of a generic struct) and `bed1ad3ca` (an option opened in place clears only its own bytes).
- The engine builds with `venom-v22`: compiler and library from commit `1ad1f7b0e`. `scripts/get-venom.sh` in the engine puts it into `~/.blood/toolchains/venom-v22`.

| Commit | Fault | State |
|---|---|---|
| `ead766576` | 1. recursive type of a storable `T` | written, one test fails |
| `419774c4a` + `9c8db7a65` | 2. `view` field of a `mut` argument | written, three tests fail, one of them an older one (point C). Belongs into one commit |
| `927fcfe51` | 4. `live_view` on a slice from `view_of_mut` | written. Alone on fault 3's older branch its neighbouring tests passed |
| `f0f0d1feb` + `1a0054975` | 3. `std.Box.view_of_mut` | written, one test fails, one regression. Belongs into one commit |
| none | 5. `mut_place_empty` that is not there | not begun |
| none | 6. a missing native library is found at the end | not begun |

## Rules for this work

The first four are the user's own.

- After each change to the compiler, build the engine with the old and the new compiler and compare: from nothing, unchanged, after a small edit, and the cache hits. A change that breaks the cache or makes builds slower is wrong, even if its tests pass.
- `check.sh`, `build.sh` and `wasm.sh` of the engine must be as fast as before. Use them as they are. If one lacks something, it goes into the engine's script.
- Each fix is its own commit, and proven means: its own tests, all of `compiler/own`, the end-to-end test, lint, ratchet and kaizen, and the engine build.
- Only to the branch `venom`. Never force, and never create `dev` again.
- No names of people, games or machines and no local paths in commits. Nothing goes into a gaps file.
- If a fix turns out wrong or much bigger than it looks, say so at once. The user then decides whether the bump waits.
- Who pushes: the coordinator. Report branch and commit.

Commit messages end with `Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>`. Before a commit is proven, its "WIP" and "NOT PROVEN" stay in, after that they go.

## Running things

```sh
T=$HOME/.blood/toolchains/venom-v22
export VENOM_BIN=$T/venom BLOOD_STD_STORE=$T/std-store
$T/venom test --timeout 300 compiler/own/flow/elem_held_tests.blood   # one file, 10 s to 2 min
$T/venom test --timeout 300 compiler/own/                             # all own tests, about 650 s
$T/venom test --timeout 800 compiler/drive/recursive_field_e2e_tests.blood
```

Gates: `sh tools/build-bdev.sh VENOM SRC DB OUT`, then with `BASE_REF=origin/venom`
`blood-dev ci ratchet-diff --base origin/venom --ratchet lint --scope std --scope compiler --include-advice` and `blood-dev kaizen --strict`. Two kaizen failures are older than this work: Python in `tools/bootstrap-venom.sh`, and `std.Cow.get`/`std.Cow.edit`.

`compiler-example/zz_dump.blood` prints slots, loans and the reason of a refusal for small functions. Copy it to `compiler/own/zz_probe_tests.blood`, put the functions into its list and test that file. It fails on purpose, because only then the output is shown. Delete the copy before the gates and never commit it.

## First: three open points in the stack

### A. A function that is accepted without these fixes is refused with `view_escapes`

```
fn vom<T>(mut v: std.Vec<T>) -> [T] { std.buf.slice_mut<T>(mut v.items, 0u64, std.Vec.len<T>(v)) }
fn run<T>(mut v: std.Vec<T>, f: fn(mut T) -> [u64]) -> [u64] from { v } { let s = vom(mut v)
 f(mut s[0u64]) }
```

- On `own-fixes`: refused. On the branch of fault 1 alone (`659f220b8`): accepted. It has to be accepted again before anything else goes on.
- The same function with `std.buf.slice_mut` in place of `vom` is refused even by the unchanged compiler. So fault 3's fix did not invent the refusal. It made a wrapper as exact as `slice_mut`, and the older false refusal now shows there too. Both forms should be accepted.
- Seen with the dump, for `run` above: the slice `s` holds the two loans that lead to `v` (4 and 5), its elements hold only the entry loan of what lies in `v` (0). The result of `f` gets loan 8: a reborrow of `s`, lent by `s[]`, whose only parent is 0. The use `mut s[0]` beside it (loan 3) has the right parents, 4 and 5. Before fault 3's fix the elements held 4 and 5 as well.
- **Where I would look, not proven:** a result that is lent out of a cell behind a handle needs the loans of that handle as parents too, as the use already has. Parents of a use: `flow/step.blood` near line 144 (`flow_inherited_words`). Parents of a result: `flow/slots.blood` near line 1077, where they are only what the read place holds. The refusal itself has an operation as its reason, so it comes from the end of the scope (`check_scope_end`, `check_scope_loan` in `check/scope.blood`) or from the return (`check_escape_bits` in `check/refills.blood`). I have not seen which.
- Counter-cases that must stay refused: the slice comes from a local `Vec`, and the callable hands on something the function owns.

### B. Two cases of `elem_held_tests` need another form

Three of its four tests pass on the stack. The fourth, "a handle that may be the lent slice itself still counts for it", stops at the case with `through`:

- `through` is written there as `f(mut vom(mut v)[0u64])`. The compiler refuses that form itself (`invalid_place`), so the case counts as unsupported. Write it as `let s = vom(mut v)`, then `f(mut s[0u64])`. That is the function of point A, so A comes first.
- The `Hook` case after it goes through the generic `said`, which can no longer show what it is meant to show. Use a function that takes the callable out of an element itself:

```
fn hooked(mut v: std.Vec<Hook>) -> [Hook] { let s = vom(mut v); let f = s[0u64].f; f(1u64) }
```

In a probe, writing through its result was refused with `cannot_mutate_immutable_borrow`. It has to stay refused. The results of all seven test files on `1a0054975` are at the end of this file.

### C. An older test now accepts what it refused

"R8.4: a callable's moved view formal names the elements behind the view" in `p0_147_ro_slice_tests` is older than this work, and fault 2's fix makes it fail: the function is accepted instead of refused.

```
struct S { xs: [u64] }
const RO: [u64] = [1u64, 2u64]
fn bad(f: fn(move view S) -> ()) { let s: S = S { xs: RO }
 let v: view S = s
 f(move v) }
```

**Treat it as a hole until the opposite is shown.** For accepting it speaks that a slice read through a `view` is read-only (test R8.5), so `f` should have no way to write. Look for a body of `f` that is accepted and writes through `xs`. If there is one, fault 2's fix is unsound and has to go. If there is none, the old test has to say so in a comment when it is changed.

## The six faults

### 1. A recursive type that contains the type parameter itself

- **Example:** the test "a recursive type of a storable T hides no view, one of an open T may" in `compiler/own/view_paths_tests.blood`, with `GBoth<W, U>`.
- **Decision:** safe with `W: std.Storable`, and only where the repeated type owns all it reaches. An open `W`, a mix of both and a callable inside stay refused.
- **Where:** `ViewWalkCtx.evidence` and `OpenNominal.Again` in `own/types/paths.blood`, `sg_mut_may_lend` in `own/sig/formals.blood`.
- **Shown:** on the stack 20 of 20 in `flow_folds_open_tests` and 7 of 8 in `view_paths_tests`. In the eighth all cases of source text pass now, also the one that needed fault 4's fix. What fails is its last line: which of eight types are cut (`unslotted_cut_roots`). See which one differs, and whether the expectation or the fix is wrong.
- **Left:** the end-to-end test has not run since its fixture was corrected, all own tests, the gates, build times.

### 2. A `view` field of a `mut` argument counts as writable

- **What it does:** what a `mut` or moved argument lets an unseen callee write names nothing behind a `view`. The refusal names the slice field and advises `view [T]` (`Why.HeldReadOnly`).
- **Where:** `sg_mut_walk` in `own/sig/formals.blood`, the message in `own/diag.blood`, `own/check/evidence.blood` and `drive_core/why_summary.blood`.
- **Shown:** about 50 probes with the unchanged compiler found no accepted write through such a field, so leaving them out opens no hole that I know of.
- **Left:** point C, and two new tests: "R10.5a" stops with `NotFound`, most likely because its last case asks for a function by a name that the probe does not find. In `plan_diag_tests` the second case, a `Vec` of slices, gets the message that names the field `items` of `Vec`, not "a slice it holds may be read-only".
- **Left, and important:** in an early run its tests took ten to twenty times the usual instructions (10.4 T and 5.1 T instead of about 0.5 T) and were stopped. Why is not known. Compare the instructions of one test file with and without this commit. If ordinary code gets slower to check, the design is wrong. On the stack the 119 tests of `p0_147_ro_slice_tests` took 61 s, so it may be gone, but I have not compared.

### 3. `std.Box.view_of_mut` refuses an element with a `view` field

- **Cause:** a signature cannot tell a handle found inside an element from the cells the slice was cut from. Only `Vec.view_of_mut` has a marker for that.
- **Fix:** the caller tells them apart by type: `LoanTable.elem_held`, `flow_seed_elem_held` (`own/flow/loans.blood`), `flow_slice_own_bits` (`own/flow/step.blood`), `flow_ty_leads_to` (`own/flow/sources.blood`), and for a declared `from` `sg_behind_view` (`own/sig/ceiling.blood`).
- **Shown:** before it was stacked, a compiler built from it accepted the intended cases in seven tiny packages and refused every counter-example.
- **Left:** points A and B, end-to-end test, all own tests, gates, build times.

### 4. `live_view` on a slice from `view_of_mut`

```
struct Pair<W, U> { a: W, b: U, now: u64 }
fn mark<W, U>(mut d: Pair<W, U>) { d.now += 1 }
fn no<W, U>(mut b: Vec<Pair<W, U>>) { let d = b.view_of_mut(); mark(mut d[0]) }
struct Xs { xs: [u64], now: u64 }
fn no2(mut b: Vec<Xs>) { let d = b.view_of_mut(); d[0].now = 1 }
```

- **Cause:** a callee that knows nothing of its `T` says of the whole `T` what it hands on. At the call `T` has fields, and two references in it seemed to share what either holds.
- **Fix:** each reference in such a `T` gets a row of its own at the call, with the place it came from: `own/sig/open_values.blood`, `CalleeOracle.open_values`.
- **Shown:** 5 of 5 in `open_values_tests` on the stack.
- **Watch:** exempting whatever lies in the same element would be unsound. It would accept a slice that an element holds of its own container.

### 5. `mut_place_empty` with a cause that is not there

- **Example:** `compiler-example/r1.blood` and `r2.blood`. Text is taken out of a list written on the spot, and an `if` follows in the same statement: `let (slot, skin) = (["x", "y", "z"][kind], if kind == 0u64 { "p" } else { "q" })`. `r3.blood` is the same without the list.
- **Where:** `flow_take` in `own/flow/step.blood` near line 69 notes a `Vacancy`, `own/check/refills.blood` reports `MutPlaceEmpty`.
- **Left:** everything. Try it with `bed1ad3ca` first, in case it is repaired there already.
- **Watch:** simply ignoring the note would be wrong if the list is freed later with that slot still in it. Test also that nothing is freed twice and nothing is lost.

### 6. A missing native library is only reported after everything has been compiled

- **Example:** the package `compiler-example/nolib`. It cost one check of the engine 33 minutes.
- **Plan of the agent who found it:** refuse at the start when a folder of `lib_dirs` is missing, otherwise link an empty program with the same libraries first. A new field `made_by` in `Link` holds the command that makes the library, and the message names it.
- **Where:** `pkg_link_validate_spec` in `compiler/drive_core/workspace/native_link.blood`. That was read in a checkout of 28 December, so look at the newest.
- **After the bump** the engine fills `made_by` in for wgpu, codecs, sdl3 and net-tls. That is an engine change of its own.
- **Left:** everything, and a build before and after, since this adds a link at the start.

## Measuring the build times

Count instructions beside seconds: with other work on the machine only the instructions can be compared.

1. Make a compiler from the branch: with the two variables above set, `$T/venom build blood.drive.main -o OUT/venom`. Then unset them and run `OUT/venom build --std-store OUT/std-store`.
2. Put a small shell program named `venom` in front of each compiler that runs `/usr/bin/time -l -a -o time.log REAL_VENOM "$@"`.
3. In a clean checkout of the engine, with its libraries fetched, for old and new each: `VENOM_BIN=the program, BLOOD_STD_STORE=its std-store, BLOOD_CACHE_DIR=an empty folder of its own`, then
   - from nothing: `scripts/build.sh --no-wasm --force`
   - unchanged: `scripts/build.sh --no-wasm` (1 s, the compiler is not started)
   - unchanged but forced: `scripts/build.sh --no-wasm --force`
   - after a small edit: change one line in `packages/world/src/animation.blood`, `scripts/build.sh --no-wasm`, then put the line back
4. Sum up "instructions retired" per build. Compare cache hits with `--self-profile` of the compiler.

Numbers so far, in G instructions:

| | from nothing | unchanged, forced | small edit |
|---|---|---|---|
| `1ad1f7b0e` against `497168ad7`, engine of 28 December | 6,390.6 / 6,380.0 | 129.6 / 129.4 | 145.8 / 145.8 |
| cache hits and misses, both | 0/678 | 678/0 | 677/1 |
| `venom-v22` against `bed1ad3ca` | 5,907.6 / 5,907.9 | | |
| engine before against after the last large merge, both `venom-v22` | 5,939.9 / 5,998.4 | 115.1 / 116.1 | 122.8 / 123.5 |

**The open question about the last row:** from nothing it took 99 s instead of 85, with only 1 % more instructions. It was measured once, on a busy machine, and on a slightly older state of that merge. Repeat it on a quiet one: engine commits `3f904b591` and `4f5c8f2ca`, each twice, in turn. If the difference stays, look for one file that holds up all others at the end, because more instructions do not explain it.

## The step to `venom-v23` in the engine

One bump with everything in it: the two fixes that `bed1ad3ca` already has, and the six above once each is proven.

1. Put the proven commits on the newest `origin/venom` and run the own tests with all of them together. Build the engine with it: no new refusals, the same times and cache hits as `venom-v22`. Report branch and commit, the coordinator pushes.
2. In the engine, on a branch of its own from main: `name`, `library` and `compiler` in `scripts/venom.pin`, and `VENOM_TOOLCHAIN` in `packages/pe-script/src/compile.blood`. The last bump, `5abb7956b`, shows both. `scripts/get-venom.sh` then builds the compiler in about ten minutes.
3. Checks: the whole `check.sh`, since this is a new compiler, `scripts/wasm.sh web`, `scripts/native.sh`, a game packed and played in the browser with `pe verify --play`, and the build times of v23 against v22.
4. A value that got lost in a browser build is the reason for `bed1ad3ca`. Try that case again in a browser build with v23. Its tests are in that commit.
5. `venom-v22` stays until v23 is proven and on main.

Stop before the build if less than 28 GB of the disk are free.

## Test results on `1a0054975`

Run with `venom-v22` in the night to 2 January. All of `compiler/own`, the end-to-end test, the gates and the build times have not run on this commit.

| File | Passed | Fails |
|---|---|---|
| `own/open_values_tests` | 5 of 5 | |
| `own/flow/elem_held_tests` | 3 of 4 | "a handle that may be the lent slice itself still counts for it" (point B) |
| `own/view_paths_tests` | 7 of 8 | "a recursive type of a storable T hides no view, one of an open T may", line 248 |
| `own/flow_folds_open_tests` | 20 of 20 | |
| `own/p0_147_ro_slice_tests` | 117 of 119 | "R8.4" (point C) and "R10.5a" |
| `own/plan_diag_tests` | 36 of 37 | "a read-only slice in a value lent mut is named by its field, ..." |
| `drive_core/why_summary_tests` | 25 of 25 | |
