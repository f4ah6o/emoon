# Replay the H10 adoption decision (Linux x64)

This checks **existing** artifacts, without a build, network access or execution
of downloaded binaries. It does not dispatch CI or approve the current checkout.
Use Node.js 24 from the repository root. If the files are already available,
skip the download and point the replay at their extracted directories.

## Inputs and trust

Review [Config A](config-a.manifest.json) and [Config B](config-b.manifest.json)
independently of the files under test. Never generate expected hashes from a
candidate in the replay. The manifests pin the original H10 head `c51bdd91`,
producer revisions, profiles, evidence JSON bytes, SDK, plan, packed executable
and (B only) helper. They are historical inputs, **not** manifests for a fresh
`workflow_dispatch`. Do not substitute rewritten commit IDs or rebuilt files.

At acquisition, verify each repository, successful run, head and artifact name
against GitHub; retain the original ZIPs and their API sizes and SHA-256 digests
before expiry. Run IDs locate downloads; offline directory names alone are not
proof of origin. For the emoon and nodecute PR runs the revision is `prHeadSha`,
not the temporary merge in `sourceSha`. The gpui.mbt and node.mbt reports use
`sourceSha` directly. Producer run IDs and evidence digests are replay inputs,
not additional fields enforced by the separate live workflow gate.

## Obtain the inputs once

Use an authenticated `gh` with read access and an empty private directory outside
the checkout. Each command below shows the artifact name and extraction root.
If artifacts have expired, use verified archived copies with this layout; do not
replace them with newer runs. A alone needs neither the B files nor node.mbt.

```bash
set -euo pipefail
root=$(mktemp -d)
d="$root/h10"
p="$root/producer"
download() { gh run download "$2" -R "$1" -n "$3" -D "$4"; }
download f4ah6o/emoon 50979666577 dsh-deliverable-A "$d/A-deliv"
download f4ah6o/emoon 50979666577 dsh-delivery-verification-cute-emoon-libnode "$d/A-report"
download f4ah6o/emoon 50979666577 dsh-deliverable-B "$d/B-deliv"
download f4ah6o/emoon 50979666577 dsh-delivery-verification-cute-emoon-node-mbt "$d/B-report"
download f4ah6o/nodecute 50960777653 moonbit-runtime-verify-cute-emoon-dsh "$p/nodecute-50960777653-artifact"
download gpui-mbt/gpui.mbt 50931787689 x11-xvfb-smoke-evidence "$p/gpui-50931787689"
download f4ah6o/node.mbt 50929483600 node-mbt-integration-evidence "$p/node-mbt-50929483600/node-mbt-integration-evidence"
download f4ah6o/node.mbt 50929483600 node-mbt-binary "$p/node-mbt-50929483600/node-mbt-binary"
```

## Replay offline

```bash
node scripts/replay_adoption.mjs --config both --manifest-dir adoption/h10 \
  --delivery-root "$d" --producer-root "$p" --out "$root/results"
```

Use `A`, `B` or `both`. Each configuration needs exactly one matching evidence
document per repository. The gate checks SHA-256 and byte count on disk for all
9 A or 11 B bindings, including the four SDK files on both sides. Module diff
requirements come from the delivered plan. Keep the inputs immutable, with no
symlinks. B must include the exact `node-mbt-binary/node-mbt` producer binary
and the delivered `B-deliv/node-mbt`.

Expect `adoption-approved` in `config-a-result.json` and `config-b-result.json`
for the archived H10 inputs. **Physical/OS IME is `NOT_RUN`**; deterministic
adapter, protocol and X11 direct-text checks do not establish it. A missing,
ambiguous, mismatched or diagnostic-only input rejects that configuration, not
its sibling. Any rejection or output error makes the process exit nonzero.
Use a new output directory each time: existing results are never replaced.

## H11 is a comparison, not an adoption

[H10](https://github.com/f4ah6o/emoon/actions/runs/50979666577) and
[H11](https://github.com/f4ah6o/emoon/actions/runs/50982249549) differ by
enabling section GC for the final link in delivery CI. The original H11 head
is `d06e2dae`. All four packed D05 reports passed 36 steps and child exit.
The SDK files and B helper matched across runs. The times below are single
moved-path launch observations, **not** a performance conclusion.

| Run | Config | dist/dsh bytes | Cold ms | Warm ms |
| --- | --- | ---: | ---: | ---: |
| H10 | A | 408,801,100 | 28,225 | 4,298 |
| H11 | A | 399,401,948 | 32,411 | 5,190 |
| H10 | B | 424,977,760 | 63,020 | 26,678 |
| H11 | B | 415,578,608 | 47,830 | 26,227 |

Both H11 binaries are 9,399,152 bytes smaller. Neither is the H10 binary.
A new adoption requires separately reviewed pins and evidence for that run.
