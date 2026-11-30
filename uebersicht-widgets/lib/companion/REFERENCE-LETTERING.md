# The original clock's lettering

The squared clock digits, weekday row, month names and `hour` / `minute`
captions in the reference image are **bitmap artwork**, not the optional
Dasaji TrueType font linked on the original page. Both historical and
author-supplied Dasaji binaries were compared; neither reproduces those
ASCII letterforms. No such font binary is included in the running widget.

Instead, this version uses the original clock's actual letterforms as small,
local, recolorable SVG paths. There is no font substitution, font installation,
remote request, or asynchronous font-loading step.

## Source and reproducibility

- [Original clock page](http://haka.sakura.ne.jp/neko/)
- [Original clock archive](http://haka.sakura.ne.jp/neko/neko_clock.nar)
- Archive SHA-256: `87e808a439d2cc7d7a897f5f46f0ceb3425f6fedb4f46a65da73a1e25e41fa67`
- Digits: original surfaces 2000–2009, including their native 9×14 cells.
- Month words: surfaces 1980–1991.
- Weekday words: the header in surface 1700.
- Clock captions: surfaces 1500 and 1520.

The generated data records each original surface and crop coordinates.
The zero has a documented legibility correction: its centre stays open through
the body instead of retaining the source-derived filled lower block. This is
applied by the generator, consistently in the clock, dates, years and calendar.
Other letterforms are retained. Lettering keeps its original proportions inside
a 10% inset of the paper plane. Hair, hands and legs still cover the ink.

To regenerate after obtaining the archive:

```sh
python3 tools/build-reference-lettering.py path/to/neko_clock.nar
npm test
```

The extractor uses Python's standard library, reads only known PNG entries,
and does not execute any code from the archive. Python is not needed to run
the clock or the tests.

## Attribution and use

These are graphics from the original **ねこみみ時計 / 猫刻** distribution,
not an independently licensed open font. The original page credits
日下こかげ for the shell art and 八ツ墓 for production/distribution.
The original lettering typeface's separate name or designer has not been
established; do not misattribute it to Dasaji.

As with the character sprites, this copy is retained for personal experimentation.
Do not assume permission for commercial use or public redistribution of the
derived letterforms. The SVG extraction is a modification of the presentation,
not a claim of authorship or an open-source font license.
