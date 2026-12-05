# cl-stb-vorbis

A faithful, function-by-function Common Lisp rewrite of [stb_vorbis 1.22](https://github.com/nothings/stb/blob/master/stb_vorbis.c). The Lisp definitions retain upstream function names (with Lisp hyphenation) and source line references so the two implementations can be compared directly.

The goal is to use Vorbis decoding from Common Lisp without depending on CFFI or a C decoder at runtime. The `cl-stb-vorbis` ASDF system depends only on Alexandria. The separate `cl-stb-vorbis/test` system uses CFFI to compare the Lisp decoder against the original C implementation.

*Ported by GPT 6.2 Sol.*

## Usage

```lisp
(ql:quickload "cl-stb-vorbis")
(cl-stb-vorbis:stb-vorbis-decode-filename #P"test/stereo.ogg")
```

## Performance

Full in-memory decode of `test/stereo.ogg` (2.4 seconds, stereo, 48 kHz) to interleaved signed 16-bit PCM. Linux x86-64, Intel Core i7-11700K, one pinned CPU. The input was loaded before timing; startup, compilation, and file I/O were excluded. Each result is the median of five batches of 20 decodes after three warm-up decodes, reported per decode. Lisp builds used `(speed 3) (safety 0)`; the original C decoder used GCC `-O3 -ffp-contract=off`.

| Implementation | ms/decode | Time relative to C |
| --- | ---: | ---: |
| Original C, GCC 16.2.1 | 1.85 | 1.00× |
| SBCL 2.6.10 | 3.67 | 1.98× |
| CCL 1.13 | 28.29 | 15.29× |
| ECL 26.5.5 | — | — |

ECL did not produce a timing: the benchmark signaled `FLOATING-POINT-INVALID-OPERATION` before completing its first timed batch. These figures represent one fixture, not a general throughput claim. The Lisp optimization settings were used for this benchmark, not prescribed for decoding untrusted input.
