# Hutter Prize: diagnostics on the current record entry

A CPU-only study of [cmix-neif 2.0](https://github.com/marwoelk/cmix-neif-2.0) (commit `35d1957`),
the entry that holds the [Hutter Prize](http://prize.hutter1.net/) record for `enwik9`.

**Outcome: no improvement was found.** Every place where a simple rule or a purpose-built
predictor might have beaten the entry was measured, and the entry was already as good or better.
Nothing here is a prize submission. The folder keeps the tools and the measurements so the work
can be repeated or continued.

## The bar

| | bytes |
|---|---|
| record archive | 89,346,392 |
| record compressor | 4,042,564 |
| record total `S` | 93,388,956 |
| a new entry must reach (1 % better) | 92,455,066 |
| gap | about 934,000 |

## What was measured

The compressor was patched to log the exact cost in bits of every byte it codes, and in a second
run the probability of every coded bit. A full compression takes about 73 hours on the test machine
(4 vCPU at 2.3 GHz, 16 GB), and runs there were capped at two hours, so each trace covers the first
21 MB of the 501 MB coder stream: all structured blocks and the first 2 MB of article text.

### Cost by block

| block | stream bytes | coded bytes | bits per byte |
|---|---|---|---|
| metadata block | 3,743,139 | 1,120,570 | 2.395 |
| census metadata block | 9,280,775 | 1,394,902 | 1.202 |
| dictionary article | 490,360 | 121,538 | 1.983 |
| contributor article | 1,685,370 | 230,963 | 1.096 |
| census template texts | 82,449 | 2,268 | 0.220 |
| redirect block | 3,651,382 | 391,997 | 0.859 |
| articles, first 2,153,755 B | 2,153,755 | 263,283 | 0.978 |

The structured blocks together cost 3.26 MB, 3.7 % of the archive. The rest is article text.

### Metadata block by field

| field | count | coded bytes | bits each |
|---|---|---|---|
| revision id as four base-100 bytes (ids from 17,000,000) | 155,612 | 448,839 | 23.08 |
| timestamp, six base-100 bytes (part B1) | 87,813 | 192,601 | 17.55 |
| page id delta | 243,425 | 192,565 | 6.33 |
| anonymous address | 35,615 | 106,469 | 23.92 |
| timestamp difference (part B2) | 155,612 | 88,838 | 4.57 |
| user id at the first mention of a name | 19,506 | 45,349 | 18.60 |
| contributor mark byte | 243,425 | 26,944 | 0.89 |
| revision id as remainder (ids below 17,000,000) | 87,813 | 16,295 | 1.48 |
| restrictions, tabs, line feeds, header | | 2,670 | |

### Article text, first 2.15 MB, by token class

Spelled-out letters 28.5 % of the cost, 2-byte dictionary words 24.0 %, 3-byte words 20.7 %,
1-byte words 11.5 %, punctuation and markup 6.7 %, spaces 2.8 %, digits 1.8 %, case flags 1.6 %,
escaped bytes 1.3 %, line feeds 0.9 %. The sample is mostly list and calendar pages; only about
0.8 MB of it is prose.

## Tests: can a purpose-built predictor beat the entry?

Each test runs a decodable (online, causal) model over the same bytes and compares it with the
measured cost of those bytes.

| test | measured | purpose-built model | result |
|---|---|---|---|
| contributor name taken from the nearest page id already named | hit lines already cost about 5 bits | hit rate about 4 % | no gain |
| repeated contributor names, identity model with recency experts | 149,402 B | 180,983 B | entry 21 % better |
| link targets completed from titles seen so far | 263,283 B (whole sample) | 9 B less | no gain (0.004 %) |
| dictionary article, alphabetical order inside each cluster | 0.909 bits (first letter) | 0.968 bits | entry already uses it |
| revision ids from 17,000,000 (page id, neighbours, density) | 448,839 B | 449,358 B | no gain |
| part B1 timestamps (density, recent rows, steady pace) | 192,601 B | 241,447 B | entry 20 % better |

## Test: are the final probabilities calibrated?

The per-bit log holds the probability at three points of the final pipeline (before the bit head,
after it, and the final 32-bit value). `apmsim2` replays extra stages on the final value.

| zone | coded bytes | best extra calibration stage | best online re-mix of the three stages | best affine correction in hindsight |
|---|---|---|---|---|
| metadata block | 1,120,570 | +179 (worse) | -113 | -62 |
| census metadata block | 1,394,902 | +2,463 (worse) | -110 | -114 |
| dictionary article | 121,538 | -9 | -15 | -5 |
| contributor article | 230,963 | +34 (worse) | +10 (worse) | -4 |
| census template texts | 2,268 | -2 | -4 | -5 |
| redirect block | 391,997 | +240 (worse) | +51 (worse) | -2 |
| articles, first 1,769,465 B | 203,613 | +47 (worse) | +26 (worse) | -2 |

Bytes relative to the entry; negative is a saving. The hindsight column is fitted on the same data
it is scored on, so it is an upper bound. The final probabilities are calibrated; there is nothing
to gain from another calibration stage. The largest saving in any zone is 113 B, about 0.01 % of
that zone.

The grammar of the stream fixes some bits, which the coder skips, and so do the text-start slots
of the dictionary article, the contributor article and the census texts. The per-bit log was lined
up with the stream in two independent ways, and they agree:

* `gmask` replays the grammar (it includes `run_mode.h` from the entry's source).
* The patched compressor writes `mask.bin`, the bit positions that actually went through the coder.

Over the 5,427,905 stream bytes both cover, the two masks are identical. In every zone no coded bit
disagrees with the stream and every byte's cost matches the per-byte trace.

## Limits of this study

* The article sample is the first 0.4 % of the article text. Anything that only shows later in
  the stream was not seen.
* No full compression run was made, so no change to the entry was verified end to end.
* Ideas that need training (a different transformer, re-rounded weights) were not tested.

## Reproducing

```sh
git clone https://github.com/marwoelk/cmix-neif-2.0 && cd cmix-neif-2.0
git checkout 35d1957
git apply /path/to/hutter-prize/diag-trace.patch
bash build.sh                       # about 7 minutes; produces comp9
mkdir run && cp comp9 run/ && ln /path/to/enwik9 run/enwik9
cd run && bash /path/to/hutter-prize/tools/trace_run.sh 6840
```

The patched compressor writes, in the run directory:

* `cost.f32`: one float32 per stream byte, its coded cost in bits.
* `bits.bin`: one 9-byte record per bit that goes through the coder: probability before the bit
  head (u16), after it (u16), the final probability (u32), and the bit (0 or 1; `0x80 | bit` where
  the coder was told the bit).
* `mask.bin`: one byte per stream byte; bit `j` is set where bit `j` went through the coder.

While a run is in progress, `archive9.cmix.temp` is the coder stream and `.dict` is the dictionary;
copy them before the run ends (`trace_run.sh` saves the dictionary as `dict.keep`). The run needs
about 10 GB of memory and 20 GB of disk.

## Tools

| file | purpose |
|---|---|
| `diag-trace.patch` | the instrumentation described above |
| `tools/trace_run.sh` | runs the patched compressor for a fixed time and cleans up |
| `tools/timed_run2.sh`, `tools/sampler.sh` | time the unmodified compressor by zone |
| `tools/streamtok.py` | tokeniser for the coder stream (dictionary codes, flags, escapes) |
| `tools/zones.py` | cost by zone and by field for the blocks between the metadata and the articles |
| `tools/artcost.py` | cost of article text by token class |
| `tools/costview.py` | prints a span of the stream with the cost of each expensive token |
| `tools/metacost.py`, `tools/metacostA.py` | cost of the metadata block by field |
| `tools/cost_fields.py`, `tools/census_pos.py`, `tools/census_parse.py` | cost of the census metadata block by field and position |
| `tools/extract_meta.py` | page table (ids, timestamps, contributors) from `enwik9` |
| `tools/contrib_map.py`, `tools/contrib_pred.py`, `tools/contrib_idmodel.py` | contributor article tests |
| `tools/linktrie.py` | link target completion test |
| `tools/dict_sorted.py` | dictionary order test |
| `tools/revid_test.py`, `tools/rev_model2.py`, `tools/ts_test.py` | revision id and timestamp tests |
| `tools/gmask.cpp` | replays the stream grammar; build with `g++ -O2 -std=c++17 -I cmix-neif-2.0/src` |
| `tools/apmsim2.c` | calibration and re-mix test on the per-bit log; build with `gcc -O2 apmsim2.c -lm` |
| `tools/weights/` | inspection of the unpacked transformer weights: inventory, entropy of the quantised values under several contexts, unused units |

## Licence

`diag-trace.patch` modifies source files of cmix-neif 2.0 and `gmask.cpp` includes one of its
headers; both fall under that project's licence, GPL-3.0. The other files are original.
