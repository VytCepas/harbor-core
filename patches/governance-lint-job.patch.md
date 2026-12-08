# Operator patch: the conventions linter in its own job (harbor#1706 item 2)

**STATUS: APPLIED on 2026-12-08** by an agent, after the operator lifted the workflow deny for this one edit. The same
branch drops the `bin/lint-conventions.sh` row from `tests/suite-durations.tsv`; the two land together (see "Why both").

**Why this is a file and not a commit.** `permissions.deny` covers `.github/workflows/**`, deliberately: that deny
exists so an agent cannot rewrite the gate that judges it, and the App cannot push a commit touching it either. See
[README.md](./README.md).

## What it fixes

The step `Enforce contracts/naming.md + house style` runs only in shard leg 1, before that leg's suites. On the
hosted harbor-core runners it took 169-272 s (5 successful runs of 2026-12-07: 47794156739, 47796304523, 47798336951,
47801709091, 47803044404). Leg 1 also gets 161 s less suite work from the scheduler for it (the table row), but the
step costs more than that, so leg 1 carries the extra. The patch moves the linter into a job `lint` that runs beside
the legs, with the same checkout depth, environment, tools and command.

## Why the lint still blocks

Today the outcome travels: step `conv` -> `suite-shard.outputs.conventions` -> `suites.outputs.conventions` and the
`suites` job's last step -> the `conventions linter` relay. After the patch it travels: step `conv` ->
`lint.outputs.conventions` -> the same two places in `suites`. So `suites` and `conventions linter` (both required on
harbor-core, `contracts/required-checks.tsv`) fail on a red lint as before, the `lint` job itself fails too, and
`public-ci` on harbor goes red on any failed job of the run (`bin/ci-mirror.sh --status`). A lint job that times out,
is cancelled or never starts publishes no `success`, and `suites` refuses anything but `success`.

## Why both

`bin/test-suite-run.sh --shard` starts shard 1 with the table's `bin/lint-conventions.sh` row (161 s) because the
linter ran there. With the linter gone from the leg, that head start would leave leg 1 about 161 s short of the
others. The row is removed in the same branch; the scheduler then treats it as 0 (its own default when the row is
absent), and `--record` does not bring it back unless `--lint` is passed. Planned split over the full manifest, 4
shards: with the row 3811 s each including 161 s of linter on shard 1, without it 3771/3771/3771/3770 s.

## The patch

All in `.github/workflows/governance.yml`.

### 1. Job `suite-shard`, the TIMEOUT comment

Before:

```yaml
  # TIMEOUT. 33 min stays. Since harbor#1172 tests/suite-durations.tsv holds the
  # MEDIAN in-CI time per suite over 85 sharded-era logs (so CI contention is
  # already in it, not a 2.73x factor on top) plus a lint-conventions row that
  # pre-loads shard 1: the full manifest predicts 2954 s per leg / 3 at a time
  # = 16.4 min, so 33 is 2x. Re-derive with `sh bin/test-suite-run.sh --plan --shard 1/2`.
```

After:

```yaml
  # TIMEOUT. 33 min stays. Since harbor#1172 tests/suite-durations.tsv holds the
  # MEDIAN in-CI time per suite over 85 sharded-era logs (so CI contention is
  # already in it, not a 2.73x factor on top). The linter is its own job (`lint`,
  # harbor#1706), so no shard is pre-loaded. Re-derive the per-leg prediction with
  # `sh bin/test-suite-run.sh --plan --shard 1/2`.
```

### 2. Job `suite-shard`, outputs: delete one line

Delete:

```yaml
      conventions: ${{ steps.out.outputs.conventions }}
```

### 3. Job `suite-shard`: delete the lint step

Delete these seven lines (they sit between the `fresh-check` step and the `doc-refs` step):

```yaml
      # CONTINUE-ON-ERROR, NOT `|| :`: the outcome is what `conventions linter`
      # relays, and the last step below still fails this leg on it. Shard 1 only.
      - name: Enforce contracts/naming.md + house style
        id: conv
        if: ${{ matrix.shard == 1 }}
        continue-on-error: true
        run: sh bin/lint-conventions.sh
```

and in the doc-refs comment just below, change `Shard 1 only, like lint-conventions, and outside` to
`Shard 1 only, and outside`.

### 4. Job `suite-shard`, step `out`

Before:

```yaml
        env:
          K: ${{ matrix.shard }}
          CONV: ${{ steps.conv.outcome }}
          RUN: ${{ steps.run.outcome }}
          DASH: ${{ steps.dash.outcome }}
        run: |
          r="$RUNNER_TEMP/suites.tsv"; [ -f "$r" ] || : > "$r"
          echo "results_$K=$(gzip -9 < "$r" | base64 | tr -d '\n')" >> "$GITHUB_OUTPUT"
          g=success
          for o in "$CONV" "$RUN" "$DASH"; do case "$o" in success|skipped) ;; *) g=failure ;; esac; done
          [ "$RUN" = success ] || g=failure
          echo "green_$K=$g" >> "$GITHUB_OUTPUT"
          echo "green=$g" >> "$GITHUB_OUTPUT"
          [ "$K" != 1 ] || echo "conventions=$CONV" >> "$GITHUB_OUTPUT"
          echo "shard $K: conventions=$CONV suites=$RUN dash=$DASH -> $g"
```

After:

```yaml
        env:
          K: ${{ matrix.shard }}
          RUN: ${{ steps.run.outcome }}
          DASH: ${{ steps.dash.outcome }}
        run: |
          r="$RUNNER_TEMP/suites.tsv"; [ -f "$r" ] || : > "$r"
          echo "results_$K=$(gzip -9 < "$r" | base64 | tr -d '\n')" >> "$GITHUB_OUTPUT"
          g=success
          for o in "$RUN" "$DASH"; do case "$o" in success|skipped) ;; *) g=failure ;; esac; done
          [ "$RUN" = success ] || g=failure
          echo "green_$K=$g" >> "$GITHUB_OUTPUT"
          echo "green=$g" >> "$GITHUB_OUTPUT"
          echo "shard $K: suites=$RUN dash=$DASH -> $g"
```

### 5. A new job `lint`, between `suite-shard` and `suites`

Insert directly above the comment `# ONE VERDICT FROM N SHARDS.` The install steps are copied verbatim from
`suite-shard`, so the linter sees the same tools it saw there (shellcheck arms F12). The block marks where the
`Install dependencies` step goes rather than repeating its download pins here, so the pins stay in one place to
copy from.

```yaml
  # THE LINTER, IN ITS OWN JOB (harbor#1706 item 2). It ran in shard 1 before that leg's
  # suites, 169-272 s on hosted runners (5 runs, 2026-12-07), which made leg 1 the slow leg.
  # Same checkout depth, environment, tools and command as there. Its outcome reaches
  # `suites` and the `conventions linter` relay where shard 1's did, so a red lint still
  # fails both, and this job fails with it.
  lint:
    name: lint-conventions
    needs: verified
    if: ${{ !cancelled() && needs.verified.outputs.verified != 'true' }}
    timeout-minutes: 15
    outputs:
      conventions: ${{ steps.conv.outcome }}
    env:
      HARBOR_CI_BASE: ${{ (github.event_name == 'push' && needs.verified.outputs.base) || format('origin/{0}', github.base_ref || 'main') }}
      HARBOR_CI_LEVEL: ${{ (inputs.level || vars.HARBOR_CI_LEVEL) }}
      HARBOR_TEST_SUITE_CACHE: ${{ github.event_name != 'push' && vars.HARBOR_TEST_SUITE_CACHE || '' }}
    runs-on: ${{ fromJSON((!github.event.repository.private || (inputs.runner || vars.HARBOR_CI_RUNNER) == 'github-hosted') && '["ubuntu-latest"]' || '["self-hosted","Linux","ARM64","harbor-pool"]') }}
    steps:
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5.1.0
        with:
          fetch-depth: 0          # lint C2 needs main..HEAD; the added-path rules diff against the base
          persist-credentials: false
      # <<< HERE: the whole step `Install dependencies (hosted runners only)` of `suite-shard`,
      #     copied unchanged (its `if:`, every pin and checksum, its comments) >>>
      - name: Install tools/ui packages
        run: |
          if command -v bun >/dev/null 2>&1; then (cd tools/ui && bun install --frozen-lockfile --ignore-scripts); fi
      - name: shellcheck arms lint rule F12 — report, do not fail, when absent
        run: |
          if command -v shellcheck >/dev/null 2>&1; then
            echo "shellcheck $(shellcheck --version | awk '/version:/ {print $2}') — F12 is armed"
          else
            echo "::warning::shellcheck absent: lint rule F12 verified NOTHING this run."
          fi
      # CONTINUE-ON-ERROR, NOT `|| :`: the outcome is what `suites` and `conventions linter`
      # relay, and the step below still fails this job on it.
      - name: Enforce contracts/naming.md + house style
        id: conv
        continue-on-error: true
        run: sh bin/lint-conventions.sh
      - name: This job is green only if the linter was
        if: ${{ !cancelled() }}
        run: '[ "${{ steps.conv.outcome }}" = success ]'

```

### 6. Job `suites`: read the linter from `lint`

Before:

```yaml
    needs: [verified, suite-shard]
```

After (only in job `suites`; the relays keep `needs: [verified, suites]`):

```yaml
    needs: [verified, suite-shard, lint]
```

Before:

```yaml
      conventions: ${{ needs.suite-shard.outputs.conventions }}
```

After:

```yaml
      conventions: ${{ needs.lint.outputs.conventions }}
```

Before (the job's last step):

```yaml
          echo "lint-conventions=${{ needs.suite-shard.outputs.conventions }} shards+combine=${{ steps.combine.outcome }}"
          [ "${{ needs.suite-shard.outputs.conventions }}" = success ] && [ "${{ steps.combine.outcome }}" = success ]
```

After:

```yaml
          echo "lint-conventions=${{ needs.lint.outputs.conventions }} shards+combine=${{ steps.combine.outcome }}"
          [ "${{ needs.lint.outputs.conventions }}" = success ] && [ "${{ steps.combine.outcome }}" = success ]
```

## After applying

`docs/index.html` lists the workflow's jobs, so regenerate it, then check, from the worktree root:

```sh
sh bin/doc-index-generate.sh --apply && sh bin/doc-fresh-verify.sh && \
  grep -c 'suite-shard.outputs.conventions\|CONV' .github/workflows/governance.yml; \
  grep -c 'needs.lint.outputs.conventions' .github/workflows/governance.yml
```

The first count must be 0 (no shard-1 reference left behind), the second 3 (the `suites` output and the two lines of
its last step).

## Falsifier

1. **Still blocks.** Push a throwaway commit to the PR branch that adds `bin/BadName.sh` (any header). The mirror run
   on harbor-core must show `lint-conventions` failed, `suites` failed, `conventions linter` failed, and `public-ci`
   on the harbor PR red. Drop the commit; all four go green.
2. **Legs balanced.** In the PR's harbor-core run, compare the four `suites K/4` job times: leg 1 no longer exceeds
   the others by the linter's ~250 s. Suite-time spread between legs (other items of harbor#1706) remains.
