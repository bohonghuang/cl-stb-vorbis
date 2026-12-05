;;;; ANSI Common Lisp port of stb_vorbis 1.22 (Sean Barrett).
;;;; Source locations refer to upstream stb_vorbis.c v1.22.

(defpackage #:cl-stb-vorbis
  (:use #:cl)
  (:shadow #:error)
  (:import-from #:alexandria #:clamp #:define-constant)
  (:export #:decoder #:info #:info-channels #:info-sample-rate #:info-max-frame-size
           #:comments #:comments-vendor #:comments-list
           #:frame #:frame-channels #:frame-start #:frame-count #:frame-bytes-consumed
           #:pcm #:pcm-samples #:pcm-channels #:pcm-sample-rate
           #:vorbis-error #:vorbis-error-code #:stb-vorbis-get-error #:stb-vorbis-get-info #:stb-vorbis-get-comment
           #:stb-vorbis-get-sample-offset #:stb-vorbis-get-file-offset #:stb-vorbis-close
           #:stb-vorbis-open-memory #:stb-vorbis-open-file #:stb-vorbis-open-file-section #:stb-vorbis-open-filename
           #:stb-vorbis-open-pushdata #:decoder-consumed #:stb-vorbis-decode-frame-pushdata #:stb-vorbis-flush-pushdata
           #:stb-vorbis-get-frame-float #:stb-vorbis-get-frame-short #:stb-vorbis-get-frame-short-interleaved
           #:stb-vorbis-get-samples-float #:stb-vorbis-get-samples-float-interleaved
           #:stb-vorbis-get-samples-short #:stb-vorbis-get-samples-short-interleaved
           #:stb-vorbis-seek-start #:stb-vorbis-seek-frame #:stb-vorbis-seek #:stb-vorbis-stream-length-in-samples
           #:stb-vorbis-stream-length-in-seconds #:stb-vorbis-decode-memory #:stb-vorbis-decode-filename))
(in-package #:cl-stb-vorbis)

(declaim (optimize (speed 3) (safety 2) (debug 1)))

(deftype octets () '(simple-array (unsigned-byte 8) (*)))
(deftype shorts () '(simple-array (signed-byte 16) (*)))
(deftype words () '(simple-array (unsigned-byte 16) (*)))
(deftype u32 () '(unsigned-byte 32))
(deftype u32s () '(simple-array (unsigned-byte 32) (*)))
(deftype u64s () '(simple-array (unsigned-byte 64) (*)))
(deftype ints () '(simple-array (signed-byte 32) (*)))
(deftype floats () '(simple-array single-float (*)))
(deftype idx () '(unsigned-byte 31))
(deftype small () '(signed-byte 30))
(deftype channel-count () '(integer 1 16))

(define-condition vorbis-error (cl:error)
  ((code :initarg :code :reader vorbis-error-code)))

(defstruct info
  (channels 1 :type channel-count)
  (sample-rate 1 :type (integer 1 #xffffffff))
  (max-frame-size 0 :type small))

;; Comment strings are UTF-8 bytes, including any embedded NULs.
(defstruct comments
  (vendor (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (list #() :type simple-vector))

;; The planar arrays are owned by the decoder and valid until the next decode.
(defstruct frame
  (channels #() :type simple-vector)
  (start 0 :type small)
  (count 0 :type small)
  (bytes-consumed 0 :type idx))

(defstruct pcm
  (samples (make-array 0 :element-type '(signed-byte 16)) :type shorts)
  (channels 1 :type channel-count)
  (sample-rate 1 :type u32))

(defstruct codebook
  (dimensions 0 :type small)
  (entries 0 :type small)
  (lengths (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (fast (make-array 0 :element-type '(signed-byte 32)) :type ints)
  (sorted (make-array 0 :element-type '(unsigned-byte 64)) :type u64s)
  (multiplicands (make-array 0 :element-type 'single-float) :type floats)
  (sequence-p nil :type boolean)
  (minimum 0f0 :type single-float))

(defstruct floor1
  (partitions (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (dimensions (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (subclasses (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (masters (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (books (make-array 0 :element-type '(signed-byte 16)) :type shorts)
  (x (make-array 0 :element-type '(unsigned-byte 16)) :type words)
  (order (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (low (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (high (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (multiplier 1 :type (integer 1 4)))

(defstruct residue
  (kind 0 :type (integer 0 2))
  (begin 0 :type small)
  (end 0 :type small)
  (part-size 1 :type (integer 1 #x1000000))
  (classbook 0 :type (unsigned-byte 8))
  (classwords 1 :type (integer 1 #xffff))
  (classdata (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (books (make-array 0 :element-type '(signed-byte 16)) :type shorts))

(defstruct mapping
  (magnitude (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (angle (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (mux (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (floors (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (residues (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (channels #() :type simple-vector))

(defstruct mode
  (block 0 :type bit)
  (mapping 0 :type (unsigned-byte 8)))

(defstruct transform
  (n 0 :type small)
  (a (make-array 0 :element-type 'single-float) :type floats)
  (b (make-array 0 :element-type 'single-float) :type floats)
  (c (make-array 0 :element-type 'single-float) :type floats)
  (window (make-array 0 :element-type 'single-float) :type floats)
  (reverse (make-array 0 :element-type '(unsigned-byte 16)) :type words))

(defstruct ogg
  (page 0 :type idx)
  (laces (make-array 255 :element-type '(unsigned-byte 8)) :type octets)
  (segment 0 :type (unsigned-byte 8))
  (segments 0 :type (unsigned-byte 8))
  (flags 0 :type (unsigned-byte 8))
  (granule -1 :type (integer -1 #xffffffff))
  (known -1 :type (integer -1 254))
  (offset 0 :type idx))

(defstruct bit-reader
  (data (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (position 0 :type idx)
  (end 0 :type idx)
  (acc 0 :type u32)
  (valid 0 :type (integer 0 32))
  (error-code 20 :type (unsigned-byte 8)))

(defstruct crc-probe
  (remaining 0 :type small)
  (start 0 :type idx)
  (crc 0 :type u32)
  (goal 0 :type u32)
  (sample -1 :type (integer -1 #xffffffff)))

(defstruct layout
  (mode (make-mode) :type mode)
  (transform (make-transform) :type transform)
  (left 0 :type small)
  (right 0 :type small)
  (end 0 :type small))

(defstruct (decoder (:constructor %make-decoder))
  (data (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (origin 0 :type idx)
  (limit 0 :type idx)
  (reader (make-bit-reader) :type bit-reader)
  (ogg (make-ogg) :type ogg)
  (audio-start (make-ogg) :type ogg)
  (seek-cursor (make-ogg) :type ogg)
  (packet-cursor (make-ogg) :type ogg)
  (last-page 0 :type idx)
  (layout (make-layout) :type layout)
  (packet (make-array 0 :element-type '(unsigned-byte 8)) :type octets)
  (push-p nil :type boolean)
  (closed-p nil :type boolean)
  (resync-p nil :type boolean)
  (probes (vector (make-crc-probe) (make-crc-probe) (make-crc-probe) (make-crc-probe))
          :type simple-vector)
  (probe-count 0 :type (integer 0 4))
  (consumed 0 :type idx)
  (error-code 0 :type (unsigned-byte 8))
  (stream nil :type (or null stream))
  (info (make-info) :type info)
  (comments (make-comments) :type comments)
  (transforms #() :type simple-vector)
  (books #() :type simple-vector)
  (floors #() :type simple-vector)
  (residues #() :type simple-vector)
  (mappings #() :type simple-vector)
  (modes #() :type simple-vector)
  (mode-bits 0 :type (integer 0 6))
  (buffers #() :type simple-vector)
  (windows #() :type simple-vector)
  (final-y #() :type simple-vector)
  (classifications #() :type simple-vector)
  (zero (make-array 16 :element-type '(unsigned-byte 8)) :type octets)
  (silent (make-array 16 :element-type '(unsigned-byte 8)) :type octets)
  (mdct-work (make-array 0 :element-type 'single-float) :type floats)
  (previous-length 0 :type small)
  (first-p t :type boolean)
  (discard 0 :type small)
  (sample-offset -1 :type (integer -1 #xffffffff))
  (total-samples -1 :type (integer -1 #xffffffff))
  (sample-position 0 :type u32)
  (buffer-start 0 :type small)
  (buffer-end 0 :type small)
  (frame (make-frame) :type frame))

(defstruct probed-page
  (start 0 :type idx)
  (end 0 :type idx)
  (sample 0 :type u32))

;; The C allocation routines (make_block_array, setup_malloc, setup_free,
;; setup_temp_malloc, setup_temp_free and vorbis_alloc) are replaced by CL
;; arrays and object lifetime. Everything below follows the default C build.

(define-constant +inverse-db-table+
  (make-array 256 :element-type 'single-float :initial-contents
   #(1.0649863f-07 1.1341951f-07 1.2079015f-07 1.2863978f-07
     1.3699951f-07 1.4590251f-07 1.5538408f-07 1.6548181f-07
     1.7623575f-07 1.8768855f-07 1.9988561f-07 2.1287530f-07
     2.2670913f-07 2.4144197f-07 2.5713223f-07 2.7384213f-07
     2.9163793f-07 3.1059021f-07 3.3077411f-07 3.5226968f-07
     3.7516214f-07 3.9954229f-07 4.2550680f-07 4.5315863f-07
     4.8260743f-07 5.1396998f-07 5.4737065f-07 5.8294187f-07
     6.2082472f-07 6.6116941f-07 7.0413592f-07 7.4989464f-07
     7.9862701f-07 8.5052630f-07 9.0579828f-07 9.6466216f-07
     1.0273513f-06 1.0941144f-06 1.1652161f-06 1.2409384f-06
     1.3215816f-06 1.4074654f-06 1.4989305f-06 1.5963394f-06
     1.7000785f-06 1.8105592f-06 1.9282195f-06 2.0535261f-06
     2.1869758f-06 2.3290978f-06 2.4804557f-06 2.6416497f-06
     2.8133190f-06 2.9961443f-06 3.1908506f-06 3.3982101f-06
     3.6190449f-06 3.8542308f-06 4.1047004f-06 4.3714470f-06
     4.6555282f-06 4.9580707f-06 5.2802740f-06 5.6234160f-06
     5.9888572f-06 6.3780469f-06 6.7925283f-06 7.2339451f-06
     7.7040476f-06 8.2047000f-06 8.7378876f-06 9.3057248f-06
     9.9104632f-06 1.0554501f-05 1.1240392f-05 1.1970856f-05
     1.2748789f-05 1.3577278f-05 1.4459606f-05 1.5399272f-05
     1.6400004f-05 1.7465768f-05 1.8600792f-05 1.9809576f-05
     2.1096914f-05 2.2467911f-05 2.3928002f-05 2.5482978f-05
     2.7139006f-05 2.8902651f-05 3.0780908f-05 3.2781225f-05
     3.4911534f-05 3.7180282f-05 3.9596466f-05 4.2169667f-05
     4.4910090f-05 4.7828601f-05 5.0936773f-05 5.4246931f-05
     5.7772202f-05 6.1526565f-05 6.5524908f-05 6.9783085f-05
     7.4317983f-05 7.9147585f-05 8.4291040f-05 8.9768747f-05
     9.5602426f-05 0.00010181521f0 0.00010843174f0 0.00011547824f0
     0.00012298267f0 0.00013097477f0 0.00013948625f0 0.00014855085f0
     0.00015820453f0 0.00016848555f0 0.00017943469f0 0.00019109536f0
     0.00020351382f0 0.00021673929f0 0.00023082423f0 0.00024582449f0
     0.00026179955f0 0.00027881276f0 0.00029693158f0 0.00031622787f0
     0.00033677814f0 0.00035866388f0 0.00038197188f0 0.00040679456f0
     0.00043323036f0 0.00046138411f0 0.00049136745f0 0.00052329927f0
     0.00055730621f0 0.00059352311f0 0.00063209358f0 0.00067317058f0
     0.00071691700f0 0.00076350630f0 0.00081312324f0 0.00086596457f0
     0.00092223983f0 0.00098217216f0 0.0010459992f0 0.0011139742f0
     0.0011863665f0 0.0012634633f0 0.0013455702f0 0.0014330129f0
     0.0015261382f0 0.0016253153f0 0.0017309374f0 0.0018434235f0
     0.0019632195f0 0.0020908006f0 0.0022266726f0 0.0023713743f0
     0.0025254795f0 0.0026895994f0 0.0028643847f0 0.0030505286f0
     0.0032487691f0 0.0034598925f0 0.0036847358f0 0.0039241906f0
     0.0041792066f0 0.0044507950f0 0.0047400328f0 0.0050480668f0
     0.0053761186f0 0.0057254891f0 0.0060975636f0 0.0064938176f0
     0.0069158225f0 0.0073652516f0 0.0078438871f0 0.0083536271f0
     0.0088964928f0 0.009474637f0 0.010090352f0 0.010746080f0
     0.011444421f0 0.012188144f0 0.012980198f0 0.013823725f0
     0.014722068f0 0.015678791f0 0.016697687f0 0.017782797f0
     0.018938423f0 0.020169149f0 0.021479854f0 0.022875735f0
     0.024362330f0 0.025945531f0 0.027631618f0 0.029427276f0
     0.031339626f0 0.033376252f0 0.035545228f0 0.037855157f0
     0.040315199f0 0.042935108f0 0.045725273f0 0.048696758f0
     0.051861348f0 0.055231591f0 0.058820850f0 0.062643361f0
     0.066714279f0 0.071049749f0 0.075666962f0 0.080584227f0
     0.085821044f0 0.091398179f0 0.097337747f0 0.10366330f0
     0.11039993f0 0.11757434f0 0.12521498f0 0.13335215f0
     0.14201813f0 0.15124727f0 0.16107617f0 0.17154380f0
     0.18269168f0 0.19456402f0 0.20720788f0 0.22067342f0
     0.23501402f0 0.25028656f0 0.26655159f0 0.28387361f0
     0.30232132f0 0.32196786f0 0.34289114f0 0.36517414f0
     0.38890521f0 0.41417847f0 0.44109412f0 0.46975890f0
     0.50028648f0 0.53279791f0 0.56742212f0 0.60429640f0
     0.64356699f0 0.68538959f0 0.72993007f0 0.77736504f0
     0.82788260f0 0.88168307f0 0.9389798f0 1.0f0))
  :test #'equalp)
(declaim (type floats +inverse-db-table+))

(define-constant +empty-octets+ (make-array 0 :element-type '(unsigned-byte 8)) :test #'equalp)

;; Forward calls retain their types without reordering the definitions.
(declaim (ftype (function (bit-reader) (values (unsigned-byte 8) &optional)) get8-packet))
(declaim (ftype (function (bit-reader (integer 0 24)) (values (unsigned-byte 24) &optional)) get-bits))
(declaim (ftype (function (bit-reader (integer 0 32)) (values null &optional)) prep-huffman))
(declaim (ftype (function (decoder small small small) (values small &optional)) vorbis-finish-frame))
(declaim (ftype (function (decoder octets idx idx) (values (member nil :packet :skip) &optional)) is-whole-packet-present))
(declaim (ftype (function (decoder) (values boolean &optional)) stb-vorbis-seek-start))
(declaim (ftype (function (decoder) (values u32 &optional)) stb-vorbis-stream-length-in-samples))
(declaim (ftype (function (decoder) (values (or null frame) &optional)) stb-vorbis-get-frame-float))
(declaim (ftype (function (octets &key (:start idx) (:end idx)) (values decoder &optional)) stb-vorbis-open-memory))

(declaim (inline get8 get32 capture-pattern bit-reverse crc32-update square ilog
                 predict-point iter-54 codebook-decode-start
                 include-in-sort point-compare uint32-compare add-entry))

(defmacro decode-raw (r c)
  `(let ((r ,r) (c ,c))
     (declare (type bit-reader r) (type codebook c))
     (locally
      (when (< (bit-reader-valid r) 10) (prep-huffman r 24))
      (let ((symbol (aref (codebook-fast c) (logand (bit-reader-acc r) 1023))))
        (declare (type (integer -1 #xffffff) symbol))
        (if (minusp symbol)
            (codebook-decode-scalar-raw r c)
            (let ((len (aref (codebook-lengths c) symbol)))
              (declare (type (unsigned-byte 8) len))
              (when (> len (bit-reader-valid r)) (error (bit-reader-error-code r)))
              (drop-bits r len)
              symbol))))))

(defmacro drop-bits (r n)
  `(let ((r ,r) (n ,n))
     (declare (type bit-reader r) (type (integer 0 32) n))
     (locally
      (setf (bit-reader-acc r) (ash (bit-reader-acc r) (- n)))
      (decf (bit-reader-valid r) n)
      nil)))

(defmacro require-packet-bits (r n)
  `(let ((r ,r) (n ,n))
     (declare (type bit-reader r) (type idx n))
     (locally
      (when (> n (+ (bit-reader-valid r) (* 8 (- (bit-reader-end r) (bit-reader-position r)))))
        (error (bit-reader-error-code r)))
      nil)))

(defmacro read-codebook (r)
  `(let ((r ,r))
     (declare (type bit-reader r))
     (locally
      (unless (= (get-bits r 24) #x564342) (error 20))
      (let* ((dim (get-bits r 16))
             (n (get-bits r 24))
             (ordered (= (get-bits r 1) 1))
             (sparse (and (not ordered) (= (get-bits r 1) 1)))
             (lengths (make-array n :element-type '(unsigned-byte 8) :initial-element 255)))
        (declare (type (unsigned-byte 16) dim) (type (unsigned-byte 24) n)
                 (type boolean ordered sparse) (type octets lengths))
        (when (and (zerop dim) (plusp n)) (error 20))
        (cond (ordered
               (loop :with i :of-type (unsigned-byte 24) := 0
                     :for len :of-type fixnum :from (1+ (get-bits r 5))
                     :while (< i n) :do
                       (when (>= len 32) (error 20))
                       (let ((run (get-bits r (ilog (- n i)))))
                         (declare (type (unsigned-byte 24) run))
                         (when (> (+ i run) n) (error 20))
                         (fill lengths len :start i :end (+ i run))
                         (incf i run))))
              (t
               (require-packet-bits r (* n (if sparse 1 5)))
               (loop :for i :of-type idx :below n :do
                 (when (or (not sparse) (= (get-bits r 1) 1))
                   (let ((len (1+ (get-bits r 5))))
                     (declare (type (integer 1 32) len))
                     (when (= len 32) (error 20))
                     (setf (aref lengths i) len))))))
        (let* ((codes (compute-codewords lengths))
               (book (make-codebook :dimensions dim :entries n :lengths lengths
                                    :fast (compute-accelerated-huffman lengths codes)
                                    :sorted (compute-sorted-huffman lengths codes)))
               (kind (get-bits r 4)))
          (declare (type u32s codes) (type codebook book) (type (unsigned-byte 4) kind))
          (unless (<= 0 kind 2) (error 20))
          (when (plusp kind)
            (when (zerop dim) (error 20))
            (let* ((minimum (float32-unpack (get32-packet r)))
                   (delta (float32-unpack (get32-packet r)))
                   (bits (1+ (get-bits r 4)))
                   (sequence (= (get-bits r 1) 1))
                   (expanded (* n dim))
                   (count (if (= kind 1) (lookup1-values n dim) expanded)))
              (declare (type single-float minimum delta) (type (integer 1 16) bits)
                       (type boolean sequence) (type fixnum expanded count))
              (when (or (zerop count) (> (* count bits)
                                        (+ (bit-reader-valid r)
                                           (* 8 (- (bit-reader-end r) (bit-reader-position r))))))
                (error 20))
              ;; Do not let a small setup packet request an unbounded type-1 expansion.
              (when (> expanded #x1000000) (error 3))
              (let ((values (make-array expanded :element-type 'single-float))
                    (last 0f0))
                (declare (type floats values) (type single-float last))
                (if (= kind 1)
                    (let ((mults (make-array count :element-type '(unsigned-byte 16))))
                      (declare (type words mults))
                      (loop :for i :of-type idx :below count :do
                        (setf (aref mults i) (get-bits r bits)))
                      (loop :for i :of-type idx :below n
                            :for offset :of-type idx :from 0 :by dim :do
                              (loop :with q :of-type idx := i
                                    :for j :of-type idx :below dim :do
                                      (multiple-value-bind (quotient remainder) (truncate q count)
                                        (declare (type idx quotient remainder))
                                        (let ((val (+ (* (aref mults remainder) delta) minimum last)))
                                          (declare (type single-float val))
                                          (setf (aref values (+ offset j)) val q quotient)
                                          (when sequence (setf last val)))))))
                    (loop :for i :of-type idx :below count
                          :for val :of-type single-float := (+ (* (get-bits r bits) delta) minimum last)
                          :do (setf (aref values i) val)
                              (when sequence (setf last val))))
                (setf (codebook-multiplicands book) values
                      (codebook-minimum book) minimum (codebook-sequence-p book) sequence))))
          book)))))

(defmacro read-floor (r book-count)
  `(let ((r ,r) (book-count ,book-count))
     (declare (type bit-reader r) (type idx book-count))
     (locally
      (case (get-bits r 16) (0 (error 4)) (1 nil) (t (error 20)))
      (let* ((n (get-bits r 5))
             (parts (make-array n :element-type '(unsigned-byte 8)))
             (classes 0))
        (declare (type (unsigned-byte 5) n) (type (integer 0 16) classes) (type octets parts))
        (loop :for i :of-type fixnum :below n
              :for p :of-type (unsigned-byte 4) := (get-bits r 4) :do
                (setf (aref parts i) p classes (max classes (1+ p))))
        (let ((dimensions (make-array classes :element-type '(unsigned-byte 8)))
              (subclasses (make-array classes :element-type '(unsigned-byte 8)))
              (masters (make-array classes :element-type '(unsigned-byte 8) :initial-element 0))
              (books (make-array (* classes 8) :element-type '(signed-byte 16) :initial-element -1)))
          (declare (type octets dimensions subclasses masters) (type shorts books))
          (loop :for i :of-type fixnum :below classes
                :for dim :of-type (integer 1 8) := (1+ (get-bits r 3))
                :for sub :of-type (unsigned-byte 2) := (get-bits r 2) :do
                  (setf (aref dimensions i) dim (aref subclasses i) sub)
                  (when (plusp sub)
                    (let ((book (get-bits r 8)))
                      (declare (type (unsigned-byte 8) book))
                      (when (>= book book-count) (error 20))
                      (setf (aref masters i) book)))
                  (loop :for j :of-type fixnum :below (ash 1 sub)
                        :for book :of-type (integer -1 254) := (1- (get-bits r 8)) :do
                          (when (>= book book-count) (error 20))
                          (setf (aref books (+ (* 8 i) j)) book)))
          (let* ((multiplier (1+ (get-bits r 2)))
                 (range (get-bits r 4))
                 (count (loop :for p :of-type (unsigned-byte 8) :across parts
                              :sum (aref dimensions p) :into total :of-type fixnum :finally (return (+ 2 total))))
                 (x (make-array count :element-type '(unsigned-byte 16)))
                 (order (make-array count :element-type '(unsigned-byte 8)))
                 (low (make-array count :element-type '(unsigned-byte 8) :initial-element 0))
                 (high (make-array count :element-type '(unsigned-byte 8) :initial-element 1)))
            (declare (type (integer 1 4) multiplier) (type (unsigned-byte 4) range)
                     (type (integer 2 250) count) (type words x) (type octets order low high))
            (setf (aref x 0) 0 (aref x 1) (ash 1 range))
            (loop :for i :of-type (unsigned-byte 8) :from 2 :below count :do
              (setf (aref x i) (get-bits r range)) (neighbors x i low high))
            (loop :for i :of-type (unsigned-byte 8) :below count :do (setf (aref order i) i))
            (setf order (sort order (lambda (a b) (declare (type (unsigned-byte 8) a b)) (point-compare x a b))))
            (loop :for i :of-type (unsigned-byte 8) :from 1 :below count :do
              (when (= (aref x (aref order i)) (aref x (aref order (1- i)))) (error 20)))
            (make-floor1 :partitions parts :dimensions dimensions :subclasses subclasses :masters masters
                         :books books :x x :order order :low low :high high :multiplier multiplier)))))))

(defmacro read-residue (r books)
  `(let ((r ,r) (books ,books))
     (declare (type bit-reader r) (type simple-vector books))
     (locally
      (let* ((kind (get-bits r 16)) (begin (get-bits r 24)) (end (get-bits r 24))
             (part (1+ (get-bits r 24))) (classes (1+ (get-bits r 6)))
             (index (get-bits r 8))
             (cascade (make-array 64 :element-type '(unsigned-byte 8)))
             (res-books (make-array (* 8 classes) :element-type '(signed-byte 16) :initial-element -1)))
        (declare (type (unsigned-byte 16) kind) (type (unsigned-byte 24) begin end)
                 (type (integer 1 #x1000000) part) (type (integer 1 64) classes)
                 (type (unsigned-byte 8) index) (type octets cascade) (type shorts res-books)
                 (dynamic-extent cascade))
        (unless (and (<= kind 2) (<= begin end) (< index (length books))) (error 20))
        (loop :for i :of-type fixnum :below classes
              :for low :of-type (unsigned-byte 3) := (get-bits r 3)
              :for high :of-type (unsigned-byte 5) := (if (= 1 (get-bits r 1)) (get-bits r 5) 0)
              :do (setf (aref cascade i) (logior low (ash high 3))))
        (loop :for i :of-type fixnum :below classes :do
          (loop :for j :of-type (unsigned-byte 4) :below 8 :when (logbitp j (aref cascade i)) :do
            (let ((b (get-bits r 8)))
              (declare (type (unsigned-byte 8) b))
              (when (>= b (length books)) (error 20))
              (setf (aref res-books (+ (* 8 i) j)) b))))
        (let* ((book (svref books index)) (dim (codebook-dimensions book))
               (entries (codebook-entries book)) (size (* dim entries)))
          (declare (type codebook book) (type small dim entries) (type fixnum size))
          (unless (plusp dim) (error 20))
          (when (> size #x1000000) (error 3))
          (let ((classdata (make-array size :element-type '(unsigned-byte 8))))
            (declare (type octets classdata))
            (loop :for i :of-type idx :below entries :for offset :of-type idx :from 0 :by dim :do
              (loop :with q :of-type idx := i
                    :for j :of-type small :downfrom (1- dim) :to 0 :do
                      (multiple-value-bind (quotient remainder) (truncate q classes)
                        (declare (type idx quotient) (type (unsigned-byte 6) remainder))
                        (setf (aref classdata (+ offset j)) remainder q quotient))))
            (make-residue :kind kind :begin begin :end end :part-size part :classbook index
                          :classwords dim :classdata classdata :books res-books)))))))

(defmacro read-mapping (r channels floor-count residue-count)
  `(let ((r ,r) (channels ,channels) (floor-count ,floor-count) (residue-count ,residue-count))
     (declare (type bit-reader r) (type channel-count channels) (type idx floor-count) (type idx residue-count))
     (locally
      (unless (zerop (get-bits r 16)) (error 20))
      (let* ((submaps (if (= (get-bits r 1) 1) (1+ (get-bits r 4)) 1))
             (steps (if (= (get-bits r 1) 1) (1+ (get-bits r 8)) 0))
             (bits (ilog (1- channels)))
             (magnitude (make-array steps :element-type '(unsigned-byte 8)))
             (angle (make-array steps :element-type '(unsigned-byte 8)))
             (mux (make-array channels :element-type '(unsigned-byte 8) :initial-element 0))
             (floors (make-array submaps :element-type '(unsigned-byte 8)))
             (residues (make-array submaps :element-type '(unsigned-byte 8)))
             (groups (make-array submaps)))
        (declare (type (integer 1 16) submaps) (type (integer 0 256) steps) (type (integer 0 4) bits)
                 (type octets magnitude angle mux floors residues) (type simple-vector groups))
        (when (> steps channels) (error 20))
        (loop :for i :of-type fixnum :below steps
              :for m :of-type (unsigned-byte 4) := (get-bits r bits)
              :for a :of-type (unsigned-byte 4) := (get-bits r bits) :do
                (unless (and (/= m a) (< m channels) (< a channels)) (error 20))
                (setf (aref magnitude i) m (aref angle i) a))
        (unless (zerop (get-bits r 2)) (error 20))
        (when (> submaps 1)
          (loop :for c :of-type fixnum :below channels
                :for s :of-type (unsigned-byte 4) := (get-bits r 4) :do
                  (when (>= s submaps) (error 20))
                  (setf (aref mux c) s)))
        (loop :for s :of-type fixnum :below submaps :do
          (get-bits r 8)
          (let ((floor (get-bits r 8)) (residue (get-bits r 8)))
            (declare (type (unsigned-byte 8) floor residue))
            (unless (and (< floor floor-count) (< residue residue-count)) (error 20))
            (setf (aref floors s) floor (aref residues s) residue
                  (svref groups s)
                  (coerce (loop :for c :of-type (unsigned-byte 5) :below channels
                                :when (= (aref mux c) s) :collect c) 'octets))))
        (make-mapping :magnitude magnitude :angle angle :mux mux :floors floors
                      :residues residues :channels groups)))))

(defmacro read-mode (r mapping-count)
  `(let ((r ,r) (mapping-count ,mapping-count))
     (declare (type bit-reader r) (type idx mapping-count))
     (locally
      (let ((block (get-bits r 1)))
        (declare (type bit block))
        (unless (and (zerop (get-bits r 16)) (zerop (get-bits r 16))) (error 20))
        (let ((mapping (get-bits r 8)))
          (declare (type (unsigned-byte 8) mapping))
          (when (>= mapping mapping-count) (error 20))
          (make-mode :block block :mapping mapping))))))

(defmacro read-comment-string (r)
  `(let ((r ,r))
     (declare (type bit-reader r))
     (locally
      (let ((size (get32-packet r)))
        (declare (type u32 size))
        (when (> size (- (bit-reader-end r) (bit-reader-position r))) (error 20))
        (let* ((at (bit-reader-position r))
               (end (+ at size)))
          (declare (type idx at end))
          (setf (bit-reader-position r) end)
          (subseq (bit-reader-data r) at end))))))

(defmacro read-comments (r)
  `(let ((r ,r))
     (declare (type bit-reader r))
     (locally
      (vorbis-validate r 3 20)
      (let* ((vendor (read-comment-string r))
             (n (get32-packet r)))
        (declare (type octets vendor) (type u32 n))
        (when (> (* 4 n) (- (bit-reader-end r) (bit-reader-position r))) (error 20))
        (let ((list (make-array n)))
          (declare (type simple-vector list))
          (loop :for i :of-type idx :below n :do (setf (svref list i) (read-comment-string r)))
          (unless (= (get-bits r 1) 1) (error 20))
          (make-comments :vendor vendor :list list))))))

(defmacro init-buffers (f channels n floor-size class-size)
  `(let ((f ,f) (channels ,channels) (n ,n) (floor-size ,floor-size) (class-size ,class-size))
     (declare (type decoder f) (type channel-count channels) (type (integer 64 8192) n) (type idx floor-size) (type idx class-size))
     (locally
      (let ((buffers (make-array channels)) (windows (make-array channels))
            (final-y (make-array channels)) (classes (make-array channels)))
        (declare (type simple-vector buffers windows final-y classes))
        (loop :for c :of-type fixnum :below channels :do
          (setf (svref buffers c) (make-array n :element-type 'single-float :initial-element 0f0)
                (svref windows c) (make-array (ash n -1) :element-type 'single-float :initial-element 0f0)
                (svref final-y c) (make-array floor-size :element-type '(signed-byte 16))
                (svref classes c) (make-array class-size :element-type '(unsigned-byte 8))))
        (setf (decoder-buffers f) buffers (decoder-windows f) windows (decoder-final-y f) final-y
              (decoder-classifications f) classes (frame-channels (decoder-frame f)) buffers
              (decoder-mdct-work f) (make-array (ash n -1) :element-type 'single-float)))
      nil)))

(defmacro imdct-butterfly (e p q a b)
  `(let ((e ,e) (p ,p) (q ,q) (a ,a) (b ,b))
     (declare (type floats e) (type small p) (type small q) (type single-float a) (type single-float b))
     (locally
      (let* ((p0 (aref e p)) (p1 (aref e (1- p)))
             (q0 (aref e q)) (q1 (aref e (1- q)))
             (x (- p0 q0)) (y (- p1 q1)))
        (declare (type single-float p0 p1 q0 q1 x y))
        (setf (aref e p) (+ p0 q0) (aref e (1- p)) (+ p1 q1)
              (aref e q) (- (* x a) (* y b)) (aref e (1- q)) (+ (* y a) (* x b))))
      nil)))

(defmacro decode-floor (r books floor y)
  `(let ((r ,r) (books ,books) (floor ,floor) (y ,y))
     (declare (type bit-reader r) (type simple-vector books) (type floor1 floor) (type shorts y))
     (block decode-floor
      (when (zerop (get-bits r 1)) (return-from decode-floor nil))
      (let* ((parts (floor1-partitions floor)) (dim (floor1-dimensions floor))
             (sub (floor1-subclasses floor)) (masters (floor1-masters floor))
             (subbooks (floor1-books floor)) (x (floor1-x floor))
             (low (floor1-low floor)) (high (floor1-high floor))
             (range (ecase (floor1-multiplier floor) (1 256) (2 128) (3 86) (4 64)))
             (bits (1- (ilog range)))
             (active (make-array 250 :element-type '(unsigned-byte 8))))
        (declare (type octets parts dim sub masters low high active) (type shorts subbooks) (type words x)
                 (type (member 256 128 86 64) range) (type (integer 6 8) bits) (dynamic-extent active))
        (setf (aref y 0) (get-bits r bits) (aref y 1) (get-bits r bits)
              (aref active 0) 1 (aref active 1) 1)
        (loop :with at :of-type (unsigned-byte 8) := 2
              :for p :of-type (unsigned-byte 8) :across parts
              :for cbits :of-type (unsigned-byte 2) := (aref sub p)
              :for mask :of-type (unsigned-byte 3) := (1- (ash 1 cbits))
              :for v :of-type idx := (if (zerop cbits) 0 (decode-raw r (svref books (aref masters p))))
              :do (loop :for j :of-type fixnum :below (aref dim p)
                        :for b :of-type (integer -1 254) := (aref subbooks (+ (* 8 p) (logand v mask)))
                        :for value :of-type idx := (if (minusp b) 0 (decode-raw r (svref books b))) :do
                          (when (>= value range) (error 21))
                          (setf (aref y at) value v (ash v (- cbits)))
                          (incf at)))
        (loop :for j :of-type (unsigned-byte 8) :from 2 :below (length x)
              :for l :of-type (unsigned-byte 8) := (aref low j)
              :for h :of-type (unsigned-byte 8) := (aref high j)
              :for pred :of-type small := (predict-point (aref x j) (aref x l) (aref x h) (aref y l) (aref y h))
              :for v :of-type (signed-byte 16) := (aref y j) :do
                (cond ((zerop v) (setf (aref active j) 0 (aref y j) pred))
                      (t (let* ((upper (- range pred)) (room (* 2 (min pred upper))))
                           (declare (type small upper room))
                           (setf (aref active l) 1 (aref active h) 1 (aref active j) 1
                                 (aref y j) (cond ((>= v room) (if (> upper pred) v (+ pred upper -1 (- v))))
                                                  ((oddp v) (- pred (ash (1+ v) -1)))
                                                  (t (+ pred (ash v -1)))))))))
        (loop :for j :of-type (unsigned-byte 8) :from 2 :below (length x)
              :when (zerop (aref active j)) :do (setf (aref y j) -1)))
      t)))

(defmacro inverse-coupling (buffers mapping n)
  `(let ((buffers ,buffers) (mapping ,mapping) (n ,n))
     (declare (type simple-vector buffers) (type mapping mapping) (type small n))
     (locally
      (let ((m (mapping-magnitude mapping)) (a (mapping-angle mapping)))
        (declare (type octets m a))
        (loop :for p :of-type small :downfrom (1- (length m)) :to 0
              :for mag :of-type floats := (svref buffers (aref m p))
              :for ang :of-type floats := (svref buffers (aref a p)) :do
                (loop :for i :of-type small :below n
                      :for x :of-type single-float := (aref mag i)
                      :for y :of-type single-float := (aref ang i) :do
                        (if (plusp x)
                            (if (plusp y) (setf (aref ang i) (- x y))
                                (setf (aref ang i) x (aref mag i) (+ x y)))
                            (if (plusp y) (setf (aref ang i) (+ x y))
                                (setf (aref ang i) x (aref mag i) (- x y)))))))
      nil)))

(defmacro check-api (f push-p)
  `(let ((f ,f) (push-p ,push-p))
     (declare (type decoder f) (type boolean push-p))
     (locally
      (cond ((decoder-closed-p f) (error 2 f))
            ((not (eq push-p (decoder-push-p f))) (error 2 f))
            (t t)))))

(defmacro next-audio-packet (f layout)
  `(let ((f ,f) (layout ,layout))
     (declare (type decoder f) (type layout layout))
     (locally
      (let ((state (decoder-ogg f)) (data (decoder-data f)) (end (decoder-limit f)))
        (declare (type ogg state) (type octets data) (type idx end))
        (loop
          :when (and (= (ogg-segment state) (ogg-segments state)) (logbitp 2 (ogg-flags state)))
            :do (return nil)
          :while (maybe-start-packet f data (ogg-offset state) end)
          :do (let ((code (catch 'vorbis-failure (vorbis-decode-initial f layout))))
                (declare (type (or null (unsigned-byte 8)) code))
                (case code ((nil) (return t)) (35 nil) (t (error code))))
          :finally (return nil))))))

(defmacro ogg-page-end (data at end)
  `(let ((data ,data) (at ,at) (end ,end))
     (declare (type octets data) (type idx at) (type idx end))
     (locally
      (when (and (<= (+ at 27) end) (capture-pattern data at) (zerop (aref data (+ at 4))))
        (let* ((laces (+ at 27)) (body (+ laces (aref data (+ at 26)))))
          (declare (type fixnum laces body))
          (when (<= body end)
            (let ((next (+ body (loop :for i :of-type fixnum :from laces :below body
                                      :sum (aref data i) :into bytes :of-type fixnum
                                      :finally (return bytes)))))
              (declare (type fixnum next))
              (when (<= next end) next))))))))

(defmacro mix-short-channel (buffers source-count mask sample)
  `(let ((buffers ,buffers) (source-count ,source-count) (mask ,mask) (sample ,sample))
     (declare (type simple-vector buffers) (type channel-count source-count) (type (integer 1 3) mask) (type small sample))
     (locally
      (let ((position (svref #(#() #(3) #(1 2) #(1 3 2) #(1 2 1 2) #(1 3 2 1 2) #(1 3 2 1 2 3)) source-count)))
               (declare (type simple-vector position))
               (loop :for i :of-type fixnum :below source-count
                     :when (logtest mask (the (integer 1 3) (svref position i)))
                       :sum (aref (the floats (svref buffers i)) sample) :into value :of-type single-float
                     :finally (return value))))))

(defmacro float-to-short (x)
  `(let ((x ,x))
     (declare (type single-float x))
     (locally
      (cond ((>= x 1f0) 32767) ((<= x -1f0) -32768)
            (t (min 32767 (round (* 32768f0 x))))))))

(defmacro copy-planar (f destination source-offset destination-offset count channels)
  `(let ((f ,f) (destination ,destination) (source-offset ,source-offset) (destination-offset ,destination-offset) (count ,count) (channels ,channels))
     (declare (type decoder f) (type simple-vector destination) (type small source-offset) (type idx destination-offset) (type idx count) (type channel-count channels))
     (locally
      (let* ((buffers (decoder-buffers f)) (source-count (info-channels (decoder-info f))))
        (declare (type simple-vector buffers) (type channel-count source-count))
            (loop :for c :of-type (integer 0 16) :below channels
                  :for dest :of-type floats := (svref destination c) :do
                    (if (< c source-count)
                        (replace dest (the floats (svref buffers c)) :start1 destination-offset
                                 :start2 source-offset :end2 (+ source-offset count))
                        (fill dest 0f0 :start destination-offset :end (+ destination-offset count)))))
      nil)))

(defmacro copy-interleaved (f destination source-offset destination-offset count channels)
  `(let ((f ,f) (destination ,destination) (source-offset ,source-offset) (destination-offset ,destination-offset) (count ,count) (channels ,channels))
     (declare (type decoder f) (type floats destination) (type small source-offset) (type idx destination-offset) (type idx count) (type channel-count channels))
     (locally
      (let* ((buffers (decoder-buffers f)) (source-count (info-channels (decoder-info f)))
             (start (* channels destination-offset)))
        (declare (type simple-vector buffers) (type channel-count source-count) (type idx start))
            (let ((dest destination))
              (declare (type floats dest))
              (loop :for i :of-type idx :below count :for j :of-type small :from source-offset
                    :for at :of-type idx :from start :by channels :do
                      (loop :for c :of-type fixnum :below channels :do
                        (setf (aref dest (+ at c)) (if (< c source-count) (aref (the floats (svref buffers c)) j) 0f0))))))
      nil)))

(defmacro planar-capacity (destination channels)
  `(let ((destination ,destination) (channels ,channels))
     (declare (type simple-vector destination) (type channel-count channels))
     (locally
      (loop :with capacity :of-type idx := (length (the (or floats shorts) (svref destination 0)))
            :for c :of-type fixnum :from 1 :below channels :do
              (setf capacity (min capacity (length (the (or floats shorts) (svref destination c)))))
            :finally (return capacity)))))

(defmacro read-samples (f dest channels samples short-p interleaved-p)
  `(let ((f ,f) (dest ,dest) (channels ,channels) (samples ,samples))
     (declare (type decoder f) (type channel-count channels) (type idx samples))
     (block read-samples
      (unless (check-api f nil) (return-from read-samples 0))
      (loop :with written :of-type idx := 0
            :while (< written samples) :do
              (let* ((start (decoder-buffer-start f))
                     (n (min (- samples written) (- (decoder-buffer-end f) start))))
                (declare (type small start n))
                (when (plusp n)
                  (,(cond ((and short-p interleaved-p) 'convert-channels-short-interleaved)
                          (short-p 'convert-samples-short)
                          (interleaved-p 'copy-interleaved)
                          (t 'copy-planar))
                   f dest start written n channels)
                  (incf written n) (incf (decoder-buffer-start f) n)))
              (when (= written samples) (return written))
              (let ((frame (stb-vorbis-get-frame-float f)))
                (declare (type (or null frame) frame))
                (unless (and frame (plusp (frame-count frame))) (return written)))
            :finally (return written)))))

(defmacro decode-all (f)
  `(let ((f ,f))
     (declare (type decoder f))
     (locally
      (let* ((info (stb-vorbis-get-info f)) (channels (info-channels info))
             (length (stb-vorbis-stream-length-in-samples f))
             (initial (* channels (if (plusp length) length 4096))))
        (declare (type info info) (type channel-count channels) (type u32 length) (type fixnum initial))
        (when (>= initial (min array-total-size-limit #x80000000)) (cl:error 'vorbis-error :code 3))
        (let ((out (make-array initial :element-type '(signed-byte 16))) (used 0))
          (declare (type shorts out) (type idx used))
          (loop :for frame :of-type (or null frame) := (stb-vorbis-get-frame-float f)
                :for n :of-type small := (if frame (frame-count frame) 0)
                :while frame :when (plusp n) :do
                  (let* ((need (+ used (* n channels))) (capacity (length out)))
                    (declare (type fixnum need) (type idx capacity))
                    (when (> need capacity)
                      (let ((next (max need (* 2 capacity))))
                        (declare (type fixnum next))
                        (when (>= next (min array-total-size-limit #x80000000)) (cl:error 'vorbis-error :code 3))
                        (let ((grown (make-array next :element-type '(signed-byte 16))))
                          (declare (type shorts grown))
                          (replace grown out :end2 used)
                          (setf out grown))))
                    (convert-channels-short-interleaved f out (frame-start frame) (truncate used channels) n channels)
                    (setf used need)))
          (make-pcm :samples (if (= used (length out)) out (subseq out 0 used))
                    :channels channels :sample-rate (info-sample-rate info)))))))

;; stb_vorbis.c:913 error
(declaim (ftype (function ((unsigned-byte 8) &optional decoder) (values t &optional)) error))
(defun error (code &optional f)
  (if f (progn (setf (decoder-error-code f) code) nil)
      (throw 'vorbis-failure code)))

;; stb_vorbis.c:992 crc32_init
(declaim (ftype (function () (values u32s &optional)) crc32-init))
(defun crc32-init ()
  (let ((table (make-array 256 :element-type '(unsigned-byte 32))))
    (declare (type u32s table))
    (loop :for i :of-type (unsigned-byte 9) :below 256
          :for crc :of-type u32 := (ash i 24) :do
            (loop :for j :of-type fixnum :below 8 :do
              (setf crc (logxor (ldb (byte 32 0) (ash crc 1))
                                (if (logbitp 31 crc) #x04c11db7 0))))
            (setf (aref table i) crc))
    table))

(defparameter *crc32-table* (crc32-init))
(declaim (type u32s *crc32-table*))

;; stb_vorbis.c:1003 crc32_update
(declaim (ftype (function (u32 (unsigned-byte 8)) (values u32 &optional)) crc32-update))
(defun crc32-update (crc byte)
  (logxor (ldb (byte 32 0) (ash crc 8))
          (aref *crc32-table* (logxor (ash crc -24) byte))))

;; stb_vorbis.c:1010 bit_reverse
(declaim (ftype (function (u32) (values u32 &optional)) bit-reverse))
(defun bit-reverse (n)
  (setf n (logior (ash (logand n #xaaaaaaaa) -1) (ash (logand n #x55555555) 1))
        n (logior (ash (logand n #xcccccccc) -2) (ash (logand n #x33333333) 2))
        n (logior (ash (logand n #xf0f0f0f0) -4) (ash (logand n #x0f0f0f0f) 4))
        n (logior (ash (logand n #xff00ff00) -8) (ash (logand n #x00ff00ff) 8)))
  (logior (ash n -16) (ash (logand n #xffff) 16)))

;; stb_vorbis.c:1019 square
(declaim (ftype (function (single-float) (values single-float &optional)) square))
(defun square (x)
  (* x x))

;; stb_vorbis.c:1027 ilog
(declaim (ftype (function (idx) (values (integer 0 31) &optional)) ilog))
(defun ilog (x)
  (integer-length x))

;; stb_vorbis.c:1057 float32_unpack
(declaim (ftype (function (u32) (values single-float &optional)) float32-unpack))
(defun float32-unpack (x)
  (let* ((mantissa (ldb (byte 21 0) x))
         (value (scale-float (float mantissa 1d0) (- (ldb (byte 10 21) x) 788))))
    (declare (type (unsigned-byte 21) mantissa) (type double-float value))
    (when (> value (float most-positive-single-float 1d0)) (error 20))
    (if (< value (float least-positive-single-float 1d0)) 0f0
        (float (if (logbitp 31 x) (- value) value) 1f0))))

;; stb_vorbis.c:1075 add_entry
(declaim (ftype (function (u32s idx u32) (values null &optional)) add-entry))
(defun add-entry (codes index code)
  (setf (aref codes index) code)
  nil)

;; stb_vorbis.c:1086 compute_codewords
(declaim (ftype (function (octets) (values u32s &optional)) compute-codewords))
(defun compute-codewords (lengths)
  (let* ((n (length lengths))
         (codes (make-array n :element-type '(unsigned-byte 32) :initial-element 0))
         (available (make-array 32 :element-type '(unsigned-byte 32) :initial-element 0))
         (first (position-if (lambda (x) (declare (type (unsigned-byte 8) x)) (< x 32)) lengths)))
    (declare (type idx n) (type (or null idx) first) (type u32s codes available)
             (dynamic-extent available))
    (when first
      (loop :for i :of-type (integer 1 32) :from 1 :to (aref lengths first)
            :do (setf (aref available i) (ash 1 (- 32 i))))
      (loop :for i :of-type idx :from (1+ first) :below n
            :for len :of-type (unsigned-byte 8) := (aref lengths i)
            :when (< len 32) :do
              (let ((z (loop :for j :of-type (integer 0 31) :downfrom len :above 0
                             :when (plusp (aref available j)) :return j :finally (return 0))))
                (declare (type (integer 0 31) z))
                (when (zerop z) (error 20))
                (let ((code (aref available z)))
                  (declare (type u32 code))
                  (setf (aref available z) 0)
                  (add-entry codes i code)
                  (loop :for j :of-type (integer 0 31) :downfrom len :above z :do
                    (setf (aref available j) (logior code (ash 1 (- 32 j)))))))))
    codes))

;; stb_vorbis.c:1134 compute_accelerated_huffman
(declaim (ftype (function (octets u32s) (values ints &optional)) compute-accelerated-huffman))
(defun compute-accelerated-huffman (lengths codes)
  (let ((fast (make-array 1024 :element-type '(signed-byte 32) :initial-element -1)))
    (declare (type ints fast))
    (loop :for i :of-type idx :below (length lengths)
          :for len :of-type (unsigned-byte 8) := (aref lengths i)
          :when (<= len 10) :do
            (let ((step (ash 1 len)))
              (declare (type (integer 2 1024) step))
              (loop :for j :of-type fixnum :from (bit-reverse (aref codes i)) :below 1024 :by step
                    :do (setf (aref fast j) i))))
    fast))

;; stb_vorbis.c:1162 uint32_compare
(declaim (ftype (function ((unsigned-byte 56) (unsigned-byte 56)) (values boolean &optional)) uint32-compare))
(defun uint32-compare (a b)
  (< (ash a -24) (ash b -24)))

;; stb_vorbis.c:1169 include_in_sort
(declaim (ftype (function ((unsigned-byte 8)) (values boolean &optional)) include-in-sort))
(defun include-in-sort (length)
  (< 10 length 32))

;; stb_vorbis.c:1179 compute_sorted_huffman
(declaim (ftype (function (octets u32s) (values u64s &optional)) compute-sorted-huffman))
(defun compute-sorted-huffman (lengths codes)
  (let* ((count (count-if #'include-in-sort lengths))
         (sorted (make-array count :element-type '(unsigned-byte 64))))
    (declare (type idx count) (type u64s sorted))
    (loop :with j :of-type idx := 0
          :for i :of-type idx :below (length lengths)
          :when (include-in-sort (aref lengths i)) :do
            (setf (aref sorted j) (logior (ash (aref codes i) 24) i))
            (incf j))
    (sort sorted #'uint32-compare)))

;; stb_vorbis.c:1233 vorbis_validate
(declaim (ftype (function (bit-reader (unsigned-byte 8) (unsigned-byte 8)) (values null &optional)) vorbis-validate))
(defun vorbis-validate (r packet-type code)
  (unless (and (= (get8-packet r) packet-type)
               (= (get-bits r 24) #x726f76) (= (get-bits r 24) #x736962))
    (error code))
  nil)

;; stb_vorbis.c:1241 lookup1_values
(declaim (ftype (function (idx (integer 1 #xffff)) (values idx &optional)) lookup1-values))
(defun lookup1-values (entries dimensions)
  (when (zerop entries) (error 20))
  (cond ((= dimensions 1) entries)
        ((>= dimensions (ilog entries)) 1)
        (t
         ;; The exponent is bounded by the bit length of the entry count.
         (loop :with low :of-type idx := 1
               :with high :of-type idx := (ash 1 (ceiling (ilog entries) dimensions))
               :while (< (1+ low) high) :do
                 (let ((mid (ash (+ low high) -1)))
                   (declare (type idx mid))
                   (if (<= (expt mid dimensions) entries) (setf low mid) (setf high mid)))
               :finally (return low)))))

;; stb_vorbis.c:1254 compute_twiddle_factors
(declaim (ftype (function (small floats floats floats) (values null &optional)) compute-twiddle-factors))
(defun compute-twiddle-factors (n a b c)
  (loop :for j :of-type small :from 0 :below (ash n -1) :by 2
        :for theta :of-type double-float := (/ (* 2d0 j pi) n)
        :for phi :of-type double-float := (/ (* (1+ j) pi) n 2d0) :do
          (setf (aref a j) (float (cos theta) 1f0) (aref a (1+ j)) (float (- (sin theta)) 1f0)
                (aref b j) (* 0.5f0 (float (cos phi) 1f0))
                (aref b (1+ j)) (* 0.5f0 (float (sin phi) 1f0))))
  (loop :for j :of-type small :from 0 :below (ash n -2) :by 2
        :for theta :of-type double-float := (/ (* 2d0 (1+ j) pi) n) :do
          (setf (aref c j) (float (cos theta) 1f0) (aref c (1+ j)) (float (- (sin theta)) 1f0)))
  nil)

;; stb_vorbis.c:1271 compute_window
(declaim (ftype (function (small floats) (values null &optional)) compute-window))
(defun compute-window (n window)
  (loop :for i :of-type small :below (ash n -1)
        :for s :of-type single-float := (float (sin (* (/ (+ i 0.5d0) (ash n -1)) 0.5d0 pi)) 1f0)
        :do (setf (aref window i) (float (sin (* 0.5d0 pi (square s))) 1f0)))
  nil)

;; stb_vorbis.c:1278 compute_bitreverse
(declaim (ftype (function (small words) (values null &optional)) compute-bitreverse))
(defun compute-bitreverse (n reverse)
  (loop :with shift :of-type fixnum := (- (ilog n) 36)
        :for i :of-type (unsigned-byte 16) :below (ash n -3) :do
          (setf (aref reverse i) (ash (ash (bit-reverse i) shift) 2)))
  nil)

;; stb_vorbis.c:1286 init_blocksize
(declaim (ftype (function ((integer 64 8192)) (values transform &optional)) init-blocksize))
(defun init-blocksize (n)
  (let ((a (make-array (ash n -1) :element-type 'single-float))
        (b (make-array (ash n -1) :element-type 'single-float))
        (c (make-array (ash n -2) :element-type 'single-float))
        (w (make-array (ash n -1) :element-type 'single-float))
        (r (make-array (ash n -3) :element-type '(unsigned-byte 16))))
    (declare (type floats a b c w) (type words r))
    (compute-twiddle-factors n a b c)
    (compute-window n w)
    (compute-bitreverse n r)
    (make-transform :n n :a a :b b :c c :window w :reverse r)))

;; stb_vorbis.c:1303 neighbors
(declaim (ftype (function (words idx octets octets) (values null &optional)) neighbors))
(defun neighbors (x at low high)
  (let ((value (aref x at)) (lo -1) (hi 65536))
    (declare (type (unsigned-byte 16) value) (type (integer -1 65536) lo hi))
    (loop :for j :of-type (unsigned-byte 8) :below at
          :for other :of-type (unsigned-byte 16) := (aref x j)
          :do (cond ((< lo other value) (setf lo other (aref low at) j))
                    ((< value other hi) (setf hi other (aref high at) j)))))
  nil)

;; stb_vorbis.c:1320 point_compare
(declaim (ftype (function (words (unsigned-byte 8) (unsigned-byte 8)) (values boolean &optional)) point-compare))
(defun point-compare (points a b)
  (< (aref points a) (aref points b)))

;; stb_vorbis.c:1337 get8
(declaim (ftype (function (octets idx) (values (unsigned-byte 8) &optional)) get8))
(defun get8 (data at)
  (aref data at))

;; stb_vorbis.c:1353 get32
(declaim (ftype (function (octets idx) (values u32 &optional)) get32))
(defun get32 (data at)
  (logior (get8 data at) (ash (get8 data (+ at 1)) 8)
          (ash (get8 data (+ at 2)) 16) (ash (get8 data (+ at 3)) 24)))

;; stb_vorbis.c:1363 getn
(declaim (ftype (function (decoder octets idx idx idx idx) (values idx &optional)) getn))
(defun getn (f data start end used limit)
  (let* ((old (decoder-packet f)) (size (+ used (- end start)))
         (buffer (if (>= (length old) size) old
                     (make-array (min limit (max size 512 (* 2 (length old))))
                                 :element-type '(unsigned-byte 8)))))
    (declare (type idx size) (type octets old buffer))
    (unless (eq buffer old)
      (replace buffer old :end2 used)
      (setf (decoder-packet f) buffer))
    (replace buffer data :start1 used :start2 start :end2 end)
    size))

;; stb_vorbis.c:1382 skip
(declaim (ftype (function (ogg idx idx (unsigned-byte 8)) (values null &optional)) skip))
(defun skip (state count end error-code)
  (let ((next (+ (ogg-offset state) count)))
    (declare (type fixnum next))
    (when (> next end) (error error-code))
    (setf (ogg-offset state) next))
  nil)

;; stb_vorbis.c:1397 set_file_offset
(declaim (ftype (function (ogg ogg) (values ogg &optional)) set-file-offset))
(defun set-file-offset (target source)
  (replace (ogg-laces target) (ogg-laces source) :end2 (ogg-segments source))
  (setf (ogg-page target) (ogg-page source)
        (ogg-segment target) (ogg-segment source)
        (ogg-segments target) (ogg-segments source)
        (ogg-flags target) (ogg-flags source)
        (ogg-granule target) (ogg-granule source)
        (ogg-known target) (ogg-known source)
        (ogg-offset target) (ogg-offset source))
  target)

;; stb_vorbis.c:1431 capture_pattern
(declaim (ftype (function (octets idx) (values boolean &optional)) capture-pattern))
(defun capture-pattern (data at)
  (and (= (get8 data at) #x4f) (= (get8 data (+ at 1)) #x67)
       (= (get8 data (+ at 2)) #x67) (= (get8 data (+ at 3)) #x53)))

;; stb_vorbis.c:1444 start_page_no_capturepattern
(declaim (ftype (function (ogg octets idx idx (unsigned-byte 8)) (values null &optional)) start-page-no-capturepattern))
(defun start-page-no-capturepattern (state data at end short-code)
  (let* ((base (+ at 27)) (count (get8 data (+ at 26)))
         (lo (get32 data (+ at 6))) (hi (get32 data (+ at 10)))
         (laces (ogg-laces state)))
    (declare (type idx base) (type (unsigned-byte 8) count) (type u32 lo hi) (type octets laces))
    (when (> (+ base count) end) (error short-code))
    (replace laces data :start2 base :end2 (+ base count))
    (setf (ogg-page state) at (ogg-offset state) (+ base count) (ogg-segment state) 0 (ogg-segments state) count
          (ogg-flags state) (get8 data (+ at 5))
          (ogg-granule state) (if (and (= lo #xffffffff) (= hi #xffffffff)) -1 lo)
          (ogg-known state) (if (minusp (ogg-granule state)) -1
                                (loop :for i :of-type (integer -1 254) :downfrom (1- count) :to 0
                                      :when (< (aref laces i) 255) :return i :finally (return -1)))))
  nil)

;; stb_vorbis.c:1497 start_page
(declaim (ftype (function (decoder ogg octets idx) (values null &optional)) start-page))
(defun start-page (f state data end)
  (let ((at (ogg-offset state)) (push-p (decoder-push-p f)))
    (declare (type idx at) (type boolean push-p))
    (when (> (+ at 27) end) (error (if push-p 1 10)))
    (unless (capture-pattern data at) (error (if push-p 21 30)))
    (unless (zerop (get8 data (+ at 4))) (error (if push-p 21 31)))
    (start-page-no-capturepattern state data at end (if push-p 1 10))))

;; stb_vorbis.c:1503 start_packet
(declaim (ftype (function (decoder octets idx idx) (values boolean &optional)) start-packet))
(defun start-packet (f data start end)
  (let ((result (is-whole-packet-present f data start end)))
    (declare (type (member nil :packet :skip) result))
    (when result (set-file-offset (decoder-ogg f) (decoder-packet-cursor f)))
    (eq result :packet)))

;; stb_vorbis.c:1518 maybe_start_packet
(declaim (ftype (function (decoder octets idx idx) (values boolean &optional)) maybe-start-packet))
(defun maybe-start-packet (f data start end)
  (let ((state (decoder-ogg f)))
    (declare (type ogg state))
    (unless (and (not (decoder-push-p f)) (= (ogg-segment state) (ogg-segments state))
                 (or (= start end) (logbitp 2 (ogg-flags state))))
      (start-packet f data start end))))

;; stb_vorbis.c:1539 next_segment
(declaim (ftype (function (ogg idx (unsigned-byte 8)) (values (unsigned-byte 8) &optional)) next-segment))
(defun next-segment (state end short-code)
  (let ((lace (aref (ogg-laces state) (ogg-segment state))))
    (declare (type (unsigned-byte 8) lace))
    (skip state lace end short-code)
    (incf (ogg-segment state))
    lace))

;; stb_vorbis.c:1563 get8_packet_raw
(declaim (ftype (function (bit-reader) (values (integer -1 255) &optional)) get8-packet-raw))
(defun get8-packet-raw (r)
  (let ((at (bit-reader-position r)))
    (declare (type idx at))
    (if (= at (bit-reader-end r)) -1
        (progn (incf (bit-reader-position r)) (get8 (bit-reader-data r) at)))))

;; stb_vorbis.c:1575 get8_packet
(declaim (ftype (function (bit-reader) (values (unsigned-byte 8) &optional)) get8-packet))
(defun get8-packet (r)
  (setf (bit-reader-valid r) 0 (bit-reader-acc r) 0)
  (let ((byte (get8-packet-raw r)))
    (declare (type (integer -1 255) byte))
    (when (minusp byte) (error (bit-reader-error-code r)))
    byte))

;; stb_vorbis.c:1582 get32_packet
(declaim (ftype (function (bit-reader) (values u32 &optional)) get32-packet))
(defun get32-packet (r)
  (let ((lo (get-bits r 24)))
    (declare (type (unsigned-byte 24) lo))
    (logior lo (ash (get-bits r 8) 24))))

;; stb_vorbis.c:1592 flush_packet
(declaim (ftype (function (bit-reader) (values null &optional)) flush-packet))
(defun flush-packet (r)
  (setf (bit-reader-position r) (bit-reader-end r)
        (bit-reader-acc r) 0 (bit-reader-valid r) 0)
  nil)

;; stb_vorbis.c:1599 get_bits
(declaim (ftype (function (bit-reader (integer 0 24)) (values (unsigned-byte 24) &optional)) get-bits))
(defun get-bits (r n)
  (when (< (bit-reader-valid r) n)
    (prep-huffman r n)
    (when (< (bit-reader-valid r) n) (error (bit-reader-error-code r))))
  (let ((value (logand (bit-reader-acc r) (1- (ash 1 n)))))
    (declare (type (unsigned-byte 24) value))
    (drop-bits r n)
    value))

;; stb_vorbis.c:1634 prep_huffman
(declaim (ftype (function (bit-reader (integer 0 32)) (values null &optional)) prep-huffman))
(defun prep-huffman (r target)
  (let ((data (bit-reader-data r)) (end (bit-reader-end r))
        (pos (bit-reader-position r)) (valid (bit-reader-valid r))
        (acc (bit-reader-acc r)))
    (declare (type octets data) (type idx end pos)
             (type (integer 0 32) valid) (type u32 acc))
    (loop :while (and (< valid target) (<= valid 24) (< pos end)) :do
      (setf acc (logior acc (ash (get8 data pos) valid)))
      (incf pos)
      (incf valid 8))
    (setf (bit-reader-position r) pos (bit-reader-valid r) valid (bit-reader-acc r) acc))
  nil)

;; stb_vorbis.c:1656 codebook_decode_scalar_raw
(declaim (ftype (function (bit-reader codebook) (values idx &optional)) codebook-decode-scalar-raw))
(defun codebook-decode-scalar-raw (r c)
  (prep-huffman r 32)
  (let* ((code (bit-reverse (bit-reader-acc r)))
         (sorted (codebook-sorted c))
         (n (length sorted)))
    (declare (type u32 code) (type u64s sorted) (type idx n))
    (loop :with low :of-type (integer -1 #x7fffffff) := -1
          :with high :of-type idx := n
          :while (< (1+ low) high) :do
            (let ((mid (ash (+ low high) -1)))
              (declare (type idx mid))
              (if (<= (ash (aref sorted mid) -24) code) (setf low mid) (setf high mid)))
          :finally
             (when (minusp low) (error (bit-reader-error-code r)))
             (let* ((entry (aref sorted low))
                    (symbol (ldb (byte 24 0) entry))
                    (len (aref (codebook-lengths c) symbol)))
               (declare (type (unsigned-byte 56) entry) (type (unsigned-byte 24) symbol)
                        (type (unsigned-byte 8) len))
               (unless (and (<= len (bit-reader-valid r))
                            (= (ash (logxor code (ash entry -24)) (- len 32)) 0))
                 (error (bit-reader-error-code r)))
               (drop-bits r len)
               (return symbol)))))

;; stb_vorbis.c:1775 codebook_decode_start
(declaim (ftype (function (bit-reader codebook) (values idx &optional)) codebook-decode-start))
(defun codebook-decode-start (r book)
  (when (zerop (length (codebook-multiplicands book))) (error 21))
  (* (decode-raw r book) (codebook-dimensions book)))

;; stb_vorbis.c:1795 codebook_decode
(declaim (ftype (function (bit-reader codebook floats small small) (values null &optional)) codebook-decode))
(defun codebook-decode (r book out at len)
  (let ((base (codebook-decode-start r book)) (values (codebook-multiplicands book)))
    (declare (type idx base) (type floats values))
    (if (codebook-sequence-p book)
        (loop :with last :of-type single-float := 0f0
              :with minimum :of-type single-float := (codebook-minimum book)
              :for i :of-type small :below (min len (codebook-dimensions book))
              :for val :of-type single-float := (+ (aref values (+ base i)) last) :do
                (incf (aref out (+ at i)) val) (setf last (+ val minimum)))
        (loop :for i :of-type small :below (min len (codebook-dimensions book)) :do
          (incf (aref out (+ at i)) (aref values (+ base i))))))
  nil)

;; stb_vorbis.c:1834 codebook_decode_step
(declaim (ftype (function (bit-reader codebook floats small small small) (values null &optional)) codebook-decode-step))
(defun codebook-decode-step (r book out at len step)
  (let ((base (codebook-decode-start r book)) (values (codebook-multiplicands book))
        (sequence (codebook-sequence-p book)))
    (declare (type idx base) (type floats values) (type boolean sequence))
    (loop :with last :of-type single-float := 0f0
          :for i :of-type small :below (min len (codebook-dimensions book))
          :for j :of-type small :from at :by step
          :for val :of-type single-float := (+ (aref values (+ base i)) last) :do
            (incf (aref out j) val) (when sequence (setf last val))))
  nil)

;; stb_vorbis.c:1865 codebook_decode_deinterleave_repeat
(declaim (ftype (function (bit-reader codebook simple-vector octets octets small small small) (values null &optional))
                codebook-decode-deinterleave-repeat))
(defun codebook-decode-deinterleave-repeat (r book outputs channels zero at n count)
  (let ((ch (length channels)) (dim (codebook-dimensions book))
        (values (codebook-multiplicands book)) (sequence (codebook-sequence-p book)))
    (declare (type (integer 1 16) ch) (type (integer 1 #xffff) dim) (type floats values) (type boolean sequence))
    (multiple-value-bind (sample lane) (truncate at ch)
      (declare (type small sample) (type (integer 0 16) lane))
      (loop :with remaining :of-type small := count
            :while (and (plusp remaining) (< sample n)) :do
              (let* ((base (codebook-decode-start r book))
                     (effective (min dim (- (* (- n sample) ch) lane))))
                (declare (type idx base) (type small effective))
                (loop :with last :of-type single-float := 0f0
                      :for i :of-type small :below effective
                      :for c :of-type (unsigned-byte 8) := (aref channels lane)
                      :for val :of-type single-float := (+ (aref values (+ base i)) last) :do
                        (when (zerop (aref zero c))
                          (incf (aref (the floats (svref outputs c)) sample) val))
                        (when sequence (setf last val))
                        (incf lane)
                        (when (= lane ch) (setf lane 0) (incf sample)))
                (decf remaining effective)))))
  nil)

;; stb_vorbis.c:1935 predict_point
(declaim (ftype (function (small small small small small) (values small &optional)) predict-point))
(defun predict-point (x x0 x1 y0 y1)
  (+ y0 (truncate (* (- y1 y0) (- x x0)) (- x1 x0))))

;; stb_vorbis.c:2034 draw_line
(declaim (ftype (function (floats small small small small small) (values null &optional)) draw-line))
(defun draw-line (output x0 y0 x1 y1 n)
  (let* ((dy (- y1 y0)) (dx (- x1 x0)) (base (truncate dy dx))
         (step (if (minusp dy) (1- base) (1+ base)))
         (rem (- (abs dy) (* (abs base) dx))))
    (declare (type small dy dx base step rem))
    (loop :with y :of-type small := y0
          :with err :of-type small := 0
          :for x :of-type small :from x0 :below (min n x1) :do
            (setf (aref output x) (* (aref output x) (aref +inverse-db-table+ (logand y 255))))
            (incf err rem)
            (if (>= err dx) (progn (decf err dx) (incf y step)) (incf y base))))
  nil)

;; stb_vorbis.c:2083 residue_decode
(declaim (ftype (function (bit-reader codebook floats small small (integer 0 2)) (values null &optional)) residue-decode))
(defun residue-decode (r book target at n kind)
  (let ((dim (codebook-dimensions book)))
    (declare (type (integer 1 #xffff) dim))
    (if (zerop kind)
        (let ((step (truncate n dim)))
          (declare (type small step))
          (loop :for k :of-type small :below step :do
            (codebook-decode-step r book target (+ at k) (- n at k) step)))
        (loop :for k :of-type small :from 0 :below n :by dim :do
          (codebook-decode r book target (+ at k) (- n k))))))

;; stb_vorbis.c:2104 decode_residue
(declaim (ftype (function (decoder residue octets small) (values null &optional)) decode-residue))
(defun decode-residue (f config channels n)
  (when (zerop (length channels)) (return-from decode-residue nil))
  (let* ((r (decoder-reader f)) (books (decoder-books f)) (out (decoder-buffers f))
         (zero (decoder-zero f)) (classes (decoder-classifications f))
         (kind (residue-kind config)) (interleaved (and (= kind 2) (notevery (lambda (c) (declare (type (unsigned-byte 8) c)) (= 1 (aref zero c))) channels)
                                                     (> (length channels) 1)))
         (limit (if (= kind 2) (* 2 n) n))
         (begin (min limit (residue-begin config)))
         (size (residue-part-size config))
         (parts (truncate (- (min limit (residue-end config)) begin) size))
         (classbook (svref books (residue-classbook config)))
         (dim (residue-classwords config))
         (classdata (residue-classdata config)) (res-books (residue-books config)))
    (declare (type bit-reader r) (type simple-vector books out classes) (type octets zero classdata)
             (type (integer 0 2) kind) (type boolean interleaved) (type small limit begin parts)
             (type (integer 1 #x1000000) size) (type (integer 1 #xffff) dim) (type codebook classbook)
             (type shorts res-books))
    (when (or (zerop parts) (every (lambda (c) (declare (type (unsigned-byte 8) c)) (= 1 (aref zero c))) channels))
      (return-from decode-residue nil))
    ;; A packet is allowed to run out of residue bits: the unwritten bins
    ;; remain zero. The tables are decoder-owned and reused on every frame.
    (catch 'vorbis-failure
      (loop :for pass :of-type (unsigned-byte 4) :below 8 :do
        (loop :for first :of-type small :from 0 :below parts :by dim
              :for count :of-type small := (min dim (- parts first)) :do
                (when (zerop pass)
                  (if interleaved
                      (let* ((q (decode-raw r classbook)) (base (* q dim)))
                        (declare (type idx q base))
                        (replace (the octets (svref classes 0)) classdata :start1 first :start2 base :end2 (+ base count)))
                      (loop :for c :of-type (unsigned-byte 8) :across channels :when (zerop (aref zero c)) :do
                        (let* ((q (decode-raw r classbook)) (base (* q dim)))
                          (declare (type idx q base))
                          (replace (the octets (svref classes c)) classdata :start1 first :start2 base :end2 (+ base count))))))
                (loop :for part :of-type small :from first :below (+ first count)
                      :for at :of-type small := (+ begin (* part size)) :do
                        (if interleaved
                            (let* ((class (aref (the octets (svref classes 0)) part))
                                   (b (aref res-books (+ (ash class 3) pass))))
                              (declare (type (unsigned-byte 8) class) (type (signed-byte 16) b))
                              (when (>= b 0)
                                (codebook-decode-deinterleave-repeat r (svref books b) out channels zero at n size)))
                            (loop :for c :of-type (unsigned-byte 8) :across channels :when (zerop (aref zero c)) :do
                              (let* ((class (aref (the octets (svref classes c)) part))
                                     (b (aref res-books (+ (ash class 3) pass))))
                                (declare (type (unsigned-byte 8) class) (type (signed-byte 16) b))
                                (when (>= b 0)
                                  (residue-decode r (svref books b) (svref out c) at (min size (max 0 (- n at))) kind))))))))))
  nil)

;; stb_vorbis.c:2408 imdct_step3_iter0_loop
(declaim (ftype (function (small floats small small floats) (values null &optional)) imdct-step3-iter0-loop))
(defun imdct-step3-iter0-loop (n e offset k a)
  (loop :for i :of-type small :below (ash n -2)
        :for p :of-type small :downfrom offset :by 8
        :for q :of-type small :downfrom (+ offset k) :by 8
        :for tw :of-type small :from 0 :by 32 :do
          (imdct-butterfly e p q (aref a tw) (aref a (1+ tw)))
          (imdct-butterfly e (- p 2) (- q 2) (aref a (+ tw 8)) (aref a (+ tw 9)))
          (imdct-butterfly e (- p 4) (- q 4) (aref a (+ tw 16)) (aref a (+ tw 17)))
          (imdct-butterfly e (- p 6) (- q 6) (aref a (+ tw 24)) (aref a (+ tw 25))))
  nil)

;; stb_vorbis.c:2453 imdct_step3_inner_r_loop
(declaim (ftype (function (small floats small small floats small) (values null &optional)) imdct-step3-inner-r-loop))
(defun imdct-step3-inner-r-loop (lim e offset k a stride)
  (loop :for i :of-type small :below (ash lim -2)
        :for p :of-type small :downfrom offset :by 8
        :for q :of-type small :downfrom (+ offset k) :by 8
        :for tw :of-type small :from 0 :by (* 4 stride) :do
          (imdct-butterfly e p q (aref a tw) (aref a (1+ tw)))
          (imdct-butterfly e (- p 2) (- q 2) (aref a (+ tw stride)) (aref a (+ tw stride 1)))
          (imdct-butterfly e (- p 4) (- q 4) (aref a (+ tw (* 2 stride))) (aref a (+ tw (* 2 stride) 1)))
          (imdct-butterfly e (- p 6) (- q 6) (aref a (+ tw (* 3 stride))) (aref a (+ tw (* 3 stride) 1))))
  nil)

;; stb_vorbis.c:2503 imdct_step3_inner_s_loop
(declaim (ftype (function (small floats small small floats small small small) (values null &optional)) imdct-step3-inner-s-loop))
(defun imdct-step3-inner-s-loop (n e offset k a tw stride step)
  (let ((a0 (aref a tw)) (b0 (aref a (1+ tw)))
        (a1 (aref a (+ tw stride))) (b1 (aref a (+ tw stride 1)))
        (a2 (aref a (+ tw (* 2 stride)))) (b2 (aref a (+ tw (* 2 stride) 1)))
        (a3 (aref a (+ tw (* 3 stride)))) (b3 (aref a (+ tw (* 3 stride) 1))))
    (declare (type single-float a0 b0 a1 b1 a2 b2 a3 b3))
    (loop :for i :of-type small :below n
          :for p :of-type small :downfrom offset :by step
          :for q :of-type small :downfrom (+ offset k) :by step :do
            (imdct-butterfly e p q a0 b0)
            (imdct-butterfly e (- p 2) (- q 2) a1 b1)
            (imdct-butterfly e (- p 4) (- q 4) a2 b2)
            (imdct-butterfly e (- p 6) (- q 6) a3 b3)))
  nil)

;; stb_vorbis.c:2554 iter_54
(declaim (ftype (function (floats small) (values null &optional)) iter-54))
(defun iter-54 (e z)
  (let* ((z0 (aref e z)) (z1 (aref e (- z 1))) (z2 (aref e (- z 2))) (z3 (aref e (- z 3)))
         (z4 (aref e (- z 4))) (z5 (aref e (- z 5))) (z6 (aref e (- z 6))) (z7 (aref e (- z 7)))
         (y0 (+ z0 z4)) (y1 (+ z1 z5)) (y2 (+ z2 z6)) (y3 (+ z3 z7))
         (k0 (- z0 z4)) (k1 (- z1 z5)) (k2 (- z2 z6)) (k3 (- z3 z7)))
    (declare (type single-float z0 z1 z2 z3 z4 z5 z6 z7 y0 y1 y2 y3 k0 k1 k2 k3))
    (setf (aref e z) (+ y0 y2) (aref e (- z 1)) (+ y1 y3)
          (aref e (- z 2)) (- y0 y2) (aref e (- z 3)) (- y1 y3)
          (aref e (- z 4)) (+ k0 k3) (aref e (- z 5)) (- k1 k2)
          (aref e (- z 6)) (- k0 k3) (aref e (- z 7)) (+ k1 k2)))
  nil)

;; stb_vorbis.c:2586 imdct_step3_inner_s_loop_ld654
(declaim (ftype (function (small floats small floats small) (values null &optional)) imdct-step3-inner-s-loop-ld654))
(defun imdct-step3-inner-s-loop-ld654 (n e offset a base-n)
  (let ((a2 (aref a (ash base-n -3))))
    (declare (type single-float a2))
    (loop :for i :of-type small :below n :for z :of-type small :downfrom offset :by 16 :do
      (let ((k0 (- (aref e z) (aref e (- z 8))))
            (k1 (- (aref e (- z 1)) (aref e (- z 9))))
            (l0 (- (aref e (- z 2)) (aref e (- z 10))))
            (l1 (- (aref e (- z 3)) (aref e (- z 11))))
            (m0 (- (aref e (- z 4)) (aref e (- z 12))))
            (m1 (- (aref e (- z 5)) (aref e (- z 13))))
            (n0 (- (aref e (- z 6)) (aref e (- z 14))))
            (n1 (- (aref e (- z 7)) (aref e (- z 15)))))
        (declare (type single-float k0 k1 l0 l1 m0 m1 n0 n1))
        (loop :for j :of-type fixnum :below 8 :do
          (incf (aref e (- z j)) (aref e (- z j 8))))
        (setf (aref e (- z 8)) k0 (aref e (- z 9)) k1
              (aref e (- z 10)) (* (+ l0 l1) a2) (aref e (- z 11)) (* (- l1 l0) a2)
              (aref e (- z 12)) m1 (aref e (- z 13)) (- m0)
              (aref e (- z 14)) (* (- n1 n0) a2) (aref e (- z 15)) (* (+ n0 n1) (- a2))))
      (iter-54 e z)
      (iter-54 e (- z 8))))
  nil)

;; stb_vorbis.c:2629 inverse_mdct
(declaim (ftype (function (floats floats transform) (values null &optional)) inverse-mdct))
(defun inverse-mdct (u v tr)
  (let* ((n (transform-n tr)) (n2 (ash n -1)) (n4 (ash n -2)) (n8 (ash n -3))
         (a (transform-a tr)) (b (transform-b tr)) (c (transform-c tr))
         (rev (transform-reverse tr)) (ld (1- (ilog n))))
    (declare (type (integer 64 8192) n) (type small n2 n4 n8 ld) (type floats a b c) (type words rev))
    ;; Fold the spectrum into the first rotation.
    (loop :for e :of-type small :from 0 :below n2 :by 4
          :for d :of-type small :downfrom (- n2 2) :by 2
          :for tw :of-type small :from 0 :by 2 :do
            (setf (aref v (1+ d)) (- (* (aref u e) (aref a tw)) (* (aref u (+ e 2)) (aref a (1+ tw))))
                  (aref v d) (+ (* (aref u e) (aref a (1+ tw))) (* (aref u (+ e 2)) (aref a tw)))))
    (loop :for d :of-type small :downfrom (- n4 2) :to 0 :by 2
          :for e :of-type small :downfrom (- n2 3) :by 4
          :for tw :of-type small :from n4 :by 2 :do
            (setf (aref v (1+ d)) (- (* (- (aref u (+ e 2))) (aref a tw)) (* (- (aref u e)) (aref a (1+ tw))))
                  (aref v d) (+ (* (- (aref u (+ e 2))) (aref a (1+ tw))) (* (- (aref u e)) (aref a tw)))))
    ;; Step 2 writes to u; step 3 operates in place.
    (loop :for e :of-type small :from 0 :below n4 :by 2
          :for tw :of-type small :downfrom (- n2 4) :by 4 :do
            (let* ((hi (+ e n4)) (v0 (aref v hi)) (v1 (aref v (1+ hi)))
                   (w0 (aref v e)) (w1 (aref v (1+ e))) (x (- v0 w0)) (y (- v1 w1)))
              (declare (type small hi) (type single-float v0 v1 w0 w1 x y))
              (setf (aref u hi) (+ v0 w0) (aref u (1+ hi)) (+ v1 w1)
                    (aref u e) (+ (* x (aref a tw)) (* y (aref a (1+ tw))))
                    (aref u (1+ e)) (- (* y (aref a tw)) (* x (aref a (1+ tw)))))))
    (imdct-step3-iter0-loop (ash n -4) u (1- n2) (- n8) a)
    (imdct-step3-iter0-loop (ash n -4) u (1- n4) (- n8) a)
    (loop :for i :of-type small :below 4 :do
      (imdct-step3-inner-r-loop (ash n -5) u (- n2 1 (* n8 i)) (- (ash n -4)) a 16))
    (loop :with l :of-type (integer 2 16) := 2
          :while (< l (ash (- ld 3) -1)) :do
            (let ((k0 (ash n (- (+ l 2)))) (lim (ash 1 (1+ l))))
              (declare (type small k0 lim))
              (loop :for i :of-type small :below lim :do
                (imdct-step3-inner-r-loop (ash n (- (+ l 4))) u (- n2 1 (* k0 i))
                                          (- (ash k0 -1)) a (ash 1 (+ l 3)))))
            (incf l)
          :finally
             (loop :for k :of-type (integer 2 16) :from l :below (- ld 6) :do
               (let ((step (ash n (- (+ k 2)))) (stride (ash 1 (+ k 3)))
                     (lim (ash 1 (1+ k))) (half (ash n (- (+ k 3)))))
                 (declare (type small step stride lim half))
                 (loop :for r :of-type small :below (ash n (- (+ k 6)))
                       :for i :of-type small :downfrom (1- n2) :by 8
                       :for tw :of-type small :from 0 :by (* 4 stride) :do
                         (imdct-step3-inner-s-loop lim u i (- half) a tw stride step)))))
    (imdct-step3-inner-s-loop-ld654 (ash n -5) u (1- n2) a n)
    ;; Steps 4–6: permute from u into v.
    (loop :for d0 :of-type small :downfrom (- n4 2) :to 0 :by 2
          :for d1 :of-type small :downfrom (- n2 2) :by 2
          :for p :of-type small :from 0
          :for k :of-type (unsigned-byte 16) := (aref rev p) :do
            (setf (aref v (1+ d1)) (aref u k) (aref v d1) (aref u (+ k 1))
                  (aref v (1+ d0)) (aref u (+ k 2)) (aref v d0) (aref u (+ k 3))))
    ;; Step 7: post-rotation in place.
    (loop :for d :of-type small :from 0 :below n4 :by 2
          :for e :of-type small :downfrom (- n2 2) :by 2
          :for tw :of-type small :from 0 :by 2 :do
            (let* ((d0 (aref v d)) (d1 (aref v (1+ d)))
                   (e0 (aref v e)) (e1 (aref v (1+ e)))
                   (x (- d0 e0)) (y (+ d1 e1)) (c0 (aref c tw)) (c1 (aref c (1+ tw)))
                   (b0 (+ (* c1 x) (* c0 y))) (b1 (- (* c1 y) (* c0 x)))
                   (b2 (+ d0 e0)) (b3 (- d1 e1)))
              (declare (type single-float d0 d1 e0 e1 x y c0 c1 b0 b1 b2 b3))
              (setf (aref v d) (+ b2 b0) (aref v (1+ d)) (+ b3 b1)
                    (aref v e) (- b2 b0) (aref v (1+ e)) (- b1 b3))))
    ;; Step 8 and reflection into the four output quarters.
    (loop :for e :of-type small :downfrom (- n2 2) :to 0 :by 2
          :for d0 :of-type small :from 0
          :for d1 :of-type small :downfrom (1- n2)
          :for d2 :of-type small :from n2
          :for d3 :of-type small :downfrom (1- n) :do
            (let* ((x (aref v e)) (y (aref v (1+ e)))
                   (b0 (aref b e)) (b1 (aref b (1+ e)))
                   (p1 (- (* x b1) (* y b0))) (p0 (- (* (- x) b0) (* y b1))))
              (declare (type single-float x y b0 b1 p0 p1))
              (setf (aref u d0) p1 (aref u d1) (- p1) (aref u d2) p0 (aref u d3) p0))))
  nil)

;; stb_vorbis.c:3059 get_window
(declaim (ftype (function (decoder small) (values floats &optional)) get-window))
(defun get-window (f n)
  (let* ((trs (decoder-transforms f)) (short (svref trs 0)))
    (declare (type simple-vector trs) (type transform short))
    (transform-window (if (= (* 2 n) (transform-n short)) short (svref trs 1)))))

;; stb_vorbis.c:3072 do_floor
(declaim (ftype (function (floor1 small floats shorts) (values null &optional)) do-floor))
(defun do-floor (floor n target y)
  (let ((x (floor1-x floor)) (order (floor1-order floor)) (mult (floor1-multiplier floor))
        (lx 0) (ly (* (aref y 0) (floor1-multiplier floor))))
    (declare (type words x) (type octets order) (type (integer 1 4) mult) (type small lx ly))
    (loop :for i :of-type idx :from 1 :below (length order)
          :for j :of-type (unsigned-byte 8) := (aref order i)
          :when (>= (aref y j) 0) :do
            (let ((hx (aref x j)) (hy (* (aref y j) mult)))
              (declare (type small hx hy))
              (draw-line target lx ly hx hy n)
              (setf lx hx ly hy)))
    (when (< lx n)
      (let ((gain (aref +inverse-db-table+ (logand ly 255))))
        (declare (type single-float gain))
        (loop :for i :of-type small :from lx :below n :do (setf (aref target i) (* (aref target i) gain))))))
  nil)

;; stb_vorbis.c:3124 vorbis_decode_initial
(declaim (ftype (function (decoder layout) (values null &optional)) vorbis-decode-initial))
(defun vorbis-decode-initial (f layout)
  (let ((r (decoder-reader f)))
    (declare (type bit-reader r))
    (unless (zerop (get-bits r 1)) (error 35))
    (let ((m (get-bits r (decoder-mode-bits f))) (modes (decoder-modes f)) (trs (decoder-transforms f)))
      (declare (type (unsigned-byte 6) m) (type simple-vector modes trs))
      (when (>= m (length modes)) (error 21))
      (let* ((mode (svref modes m)) (block (mode-block mode))
             (tr (svref trs block)) (n (transform-n tr)) (n2 (ash n -1))
             (short (transform-n (svref trs 0)))
             (prev-short (and (= block 1) (zerop (get-bits r 1))))
             (next-short (and (= block 1) (zerop (get-bits r 1)))))
        (declare (type mode mode) (type bit block) (type transform tr) (type small n n2 short)
                 (type boolean prev-short next-short))
        (setf (layout-mode layout) mode (layout-transform layout) tr
              (layout-left layout) (if prev-short (ash (- n short) -2) 0)
              (layout-right layout) (if next-short (ash (- (* 3 n) short) -2) n2)
              (layout-end layout) (if next-short (ash (+ (* 3 n) short) -2) n)))))
  nil)

;; stb_vorbis.c:3180 vorbis_decode_packet_rest
(declaim (ftype (function (decoder mode transform) (values null &optional)) vorbis-decode-packet-rest))
(defun vorbis-decode-packet-rest (f mode tr)
  (let* ((r (decoder-reader f)) (books (decoder-books f)) (floors (decoder-floors f))
         (ys (decoder-final-y f)) (buffers (decoder-buffers f)) (silent (decoder-silent f))
         (zero (decoder-zero f)) (work (decoder-mdct-work f))
         (map (svref (decoder-mappings f) (mode-mapping mode)))
         (mux (mapping-mux map)) (subfloors (mapping-floors map))
         (groups (mapping-channels map)) (residues (mapping-residues map))
         (mag (mapping-magnitude map)) (ang (mapping-angle map))
         (n2 (ash (transform-n tr) -1)))
    (declare (type bit-reader r) (type simple-vector books floors ys buffers groups)
             (type octets silent zero mux subfloors residues mag ang) (type mapping map) (type small n2)
             (type floats work))
    (loop :for c :of-type small :below (length mux) :do
      (let* ((floor (svref floors (aref subfloors (aref mux c))))
             (y (svref ys c))
             (present (eq t (catch 'vorbis-failure (decode-floor r books floor y)))))
        (declare (type floor1 floor) (type shorts y) (type boolean present))
        (setf (aref silent c) (if present 0 1) (aref zero c) (aref silent c))
        (fill (the floats (svref buffers c)) 0f0 :end n2)))
    (loop :for m :of-type (unsigned-byte 8) :across mag
          :for a :of-type (unsigned-byte 8) :across ang
          :when (or (zerop (aref zero m)) (zerop (aref zero a))) :do
            (setf (aref zero m) 0 (aref zero a) 0))
    (loop :for g :of-type octets :across groups
          :for j :of-type (unsigned-byte 8) :across residues :do
            (decode-residue f (svref (decoder-residues f) j) g n2))
    (inverse-coupling buffers map n2)
    (loop :for c :of-type small :below (length mux)
          :for buffer :of-type floats := (svref buffers c) :do
            (if (zerop (aref silent c))
                (progn
                  (do-floor (svref floors (aref subfloors (aref mux c))) n2 buffer (svref ys c))
                  (inverse-mdct buffer work tr))
                (fill buffer 0f0 :end (transform-n tr)))))
  nil)

;; stb_vorbis.c:3449 vorbis_decode_packet
(declaim (ftype (function (decoder layout) (values frame &optional)) vorbis-decode-packet))
(defun vorbis-decode-packet (f layout)
  (vorbis-decode-packet-rest f (layout-mode layout) (layout-transform layout))
  (flush-packet (decoder-reader f))
  (let* ((n (transform-n (layout-transform layout))) (n2 (ash n -1))
         (left (layout-left layout)) (right (layout-right layout)) (end (layout-end layout))
         (state (decoder-ogg f)) (frame (decoder-frame f))
         (current (decoder-sample-offset f)) (truncated nil))
    (declare (type small n n2 left right end) (type ogg state) (type frame frame)
             (type (integer -1 #xffffffff) current) (type boolean truncated))
    (cond ((decoder-first-p f)
           (setf current (ldb (byte 32 0) (- n2))
                 (decoder-discard f) (- n end) (decoder-first-p f) nil))
          ((plusp (decoder-discard f))
           (let ((skip (min (decoder-discard f) (- right left))))
             (declare (type small skip))
             (incf left skip) (decf (decoder-discard f) skip))))
    (when (= (1- (ogg-segment state)) (ogg-known state))
      (let ((granule (ogg-granule state)))
        (declare (type (integer -1 #xffffffff) granule))
        (cond ((and (>= current 0) (logbitp 2 (ogg-flags state))
                    (< granule (ldb (byte 32 0) (+ current (- end left)))))
               (setf end (min end (+ left (max 0 (- granule current))))
                     current (ldb (byte 32 0) (+ current end)) truncated t))
              (t (setf current (ldb (byte 32 0) (- granule (- n2 left))))))))
    (when (and (>= current 0) (not truncated))
      (setf current (ldb (byte 32 0) (+ current (- right left)))))
    (setf (decoder-sample-offset f) current)
    (let ((count (vorbis-finish-frame f end left right)))
      (declare (type small count))
      (setf (frame-start frame) left (frame-count frame) count
            (decoder-buffer-start f) left (decoder-buffer-end f) (+ left count))
      (incf (decoder-sample-position f) count))
    frame))

;; stb_vorbis.c:3456 vorbis_finish_frame
(declaim (ftype (function (decoder small small small) (values small &optional)) vorbis-finish-frame))
(defun vorbis-finish-frame (f end left right)
  (let ((prev (decoder-previous-length f)) (buffers (decoder-buffers f)) (saved (decoder-windows f)))
    (declare (type small prev) (type simple-vector buffers saved))
    (when (plusp prev)
      (let ((w (get-window f prev)))
        (declare (type floats w))
        (loop :for b :of-type floats :across buffers :for p :of-type floats :across saved :do
          (loop :for j :of-type small :below prev
                :for k :of-type small :from left
                :for back :of-type small :downfrom (1- prev) :do
                  (setf (aref b k) (+ (* (aref b k) (aref w j)) (* (aref p j) (aref w back))))))))
    (setf (decoder-previous-length f) (max 0 (- end right)))
    (when (> end right)
      (loop :for b :of-type floats :across buffers :for p :of-type floats :across saved :do
        (replace p b :start2 right :end2 end)))
    (if (zerop prev) 0 (max 0 (- (min end right) left)))))

;; stb_vorbis.c:3509 vorbis_pump_first_frame
(declaim (ftype (function (decoder) (values boolean &optional)) vorbis-pump-first-frame))
(defun vorbis-pump-first-frame (f)
  (not (null (stb-vorbis-get-frame-float f))))

;; stb_vorbis.c:3519 is_whole_packet_present
(declaim (ftype (function (decoder octets idx idx) (values (member nil :packet :skip) &optional)) is-whole-packet-present))
(defun is-whole-packet-present (f data start end)
  ;; Probe on a scratch cursor so partial push input changes no lacing state.
  (let* ((state (set-file-offset (decoder-packet-cursor f) (decoder-ogg f)))
         (r (decoder-reader f)) (push-p (decoder-push-p f)) (short-code (if push-p 1 10))
         (crossing nil) (skip nil) (packet-start start) (stored 0))
    (declare (type ogg state) (type bit-reader r) (type boolean push-p crossing skip)
             (type (member 1 10) short-code) (type idx packet-start stored))
    (setf (ogg-offset state) start)
    (loop
      :when (= (ogg-segment state) (ogg-segments state)) :do
        (when (= (ogg-offset state) end)
          (cond (push-p (error 1)) (crossing (error 10)) (t (return nil))))
        (start-page f state data end)
        (cond (crossing (unless (logbitp 0 (ogg-flags state)) (error (if push-p 21 32))))
              ((logbitp 0 (ogg-flags state))
               (if (and push-p (zerop (decoder-previous-length f)) (not (decoder-first-p f)))
                   (setf skip t)
                   (error (if push-p 21 32)))))
        (setf packet-start (ogg-offset state))
      :when (< (ogg-segment state) (ogg-segments state)) :do
        (let* ((lace (next-segment state end short-code)) (pos (ogg-offset state)))
          (declare (type (unsigned-byte 8) lace) (type idx pos))
          (when (or (< lace 255) (= (ogg-segment state) (ogg-segments state)))
            (when (and (not skip) (or crossing (= lace 255)))
              (setf stored (getn f data packet-start pos stored (- end start))))
            (when (< lace 255)
              (setf (bit-reader-data r) (if crossing (decoder-packet f) data)
                    (bit-reader-position r) (if crossing 0 packet-start)
                    (bit-reader-end r) (if crossing stored pos)
                    (bit-reader-valid r) 0 (bit-reader-acc r) 0)
              (return (if skip :skip :packet)))
            (setf crossing t))))))

;; stb_vorbis.c:3580 start_decoder
(declaim (ftype (function (decoder octets idx idx) (values decoder &optional)) start-decoder))
(defun start-decoder (f data start end)
  (let ((r (decoder-reader f)) (state (decoder-ogg f)))
    (declare (type bit-reader r) (type ogg state))
    (when (> (+ start 28) end) (error (if (decoder-push-p f) 1 10)))
    (unless (capture-pattern data start) (error 30))
    (unless (zerop (aref data (+ start 4))) (error 31))
    (unless (and (= (logand 7 (aref data (+ start 5))) 2) (= (aref data (+ start 26)) 1))
      (error 34))
    (unless (= (aref data (+ start 27)) 30)
      (when (and (= (aref data (+ start 27)) 64) (<= (+ start 36) end)
                 (equalp (subseq data (+ start 28) (+ start 36)) #(102 105 115 104 101 97 100 0)))
        (error 38))
      (error 34))
    (unless (start-packet f data start end) (error 10))
    (vorbis-validate r 1 34)
    (unless (zerop (get32-packet r)) (error 34))
    (let* ((channels (get-bits r 8)) (rate (get32-packet r)))
      (declare (type (unsigned-byte 8) channels) (type u32 rate))
      (when (or (zerop channels) (zerop rate)) (error 34))
      (when (> channels 16) (error 5))
      (get32-packet r) (get32-packet r) (get32-packet r)
      (let* ((lo (get-bits r 4)) (hi (get-bits r 4))
             (n0 (ash 1 lo)) (n1 (ash 1 hi)))
        (declare (type (unsigned-byte 4) lo hi) (type (integer 1 32768) n0 n1))
        (unless (<= 6 lo hi 13) (error 20))
        (unless (= (get-bits r 1) 1) (error 34))
        (unless (maybe-start-packet f data (ogg-offset state) end) (error 10))
        (setf (decoder-comments f) (read-comments r))
        (unless (maybe-start-packet f data (ogg-offset state) end) (error 10))
        (vorbis-validate r 5 20)
        (let ((books (make-array (1+ (get-bits r 8)))))
          (declare (type simple-vector books))
          (loop :for i :of-type fixnum :below (length books) :do (setf (svref books i) (read-codebook r)))
          (loop :for i :of-type fixnum :below (1+ (get-bits r 6)) :do
            (unless (zerop (get-bits r 16)) (error 20)))
          (let* ((floors (make-array (1+ (get-bits r 6))))
                 (floor-size 0)
                 (class-size 0))
            (declare (type simple-vector floors) (type idx floor-size class-size))
            (loop :for i :of-type fixnum :below (length floors) :do
              (let ((floor (read-floor r (length books))))
                (declare (type floor1 floor))
                (setf (svref floors i) floor floor-size (max floor-size (length (floor1-x floor))))))
            (let ((residues (make-array (1+ (get-bits r 6)))))
              (declare (type simple-vector residues))
              (loop :for i :of-type fixnum :below (length residues) :do
                (let* ((residue (read-residue r books))
                       (limit (if (= 2 (residue-kind residue)) n1 (ash n1 -1))))
                  (declare (type residue residue) (type fixnum limit))
                  (setf (svref residues i) residue
                        class-size (max class-size
                                        (truncate (- (min limit (residue-end residue))
                                                     (min limit (residue-begin residue)))
                                                  (residue-part-size residue))))))
              (let ((mappings (make-array (1+ (get-bits r 6)))))
                (declare (type simple-vector mappings))
                (loop :for i :of-type fixnum :below (length mappings) :do
                  (setf (svref mappings i) (read-mapping r channels (length floors) (length residues))))
                (let ((modes (make-array (1+ (get-bits r 6)))))
                  (declare (type simple-vector modes))
                  (loop :for i :of-type fixnum :below (length modes) :do
                    (setf (svref modes i) (read-mode r (length mappings))))
                  (setf (decoder-info f) (make-info :channels channels :sample-rate rate :max-frame-size (ash n1 -1))
                        (decoder-books f) books (decoder-floors f) floors (decoder-residues f) residues
                        (decoder-mappings f) mappings (decoder-modes f) modes
                        (decoder-mode-bits f) (ilog (1- (length modes)))
                        (decoder-transforms f) (vector (init-blocksize n0) (init-blocksize n1)))
                  (init-buffers f channels n1 floor-size class-size))))))))
    (set-file-offset (decoder-audio-start f) state)
    (setf (bit-reader-error-code r) 21)
    f))

;; stb_vorbis.c:4208 vorbis_deinit
(declaim (ftype (function (decoder) (values null &optional)) vorbis-deinit))
(defun vorbis-deinit (f)
    (when (decoder-stream f) (close (decoder-stream f)))
    (setf (decoder-closed-p f) t (decoder-stream f) nil
          (decoder-data f) +empty-octets+ (decoder-packet f) +empty-octets+
          (bit-reader-data (decoder-reader f)) +empty-octets+
          (decoder-books f) #() (decoder-floors f) #() (decoder-residues f) #()
          (decoder-mappings f) #() (decoder-modes f) #() (decoder-transforms f) #()
          (decoder-buffers f) #() (decoder-windows f) #() (decoder-final-y f) #()
          (decoder-classifications f) #() (decoder-last-page f) 0
          (decoder-mdct-work f) (make-array 0 :element-type 'single-float)
          (frame-channels (decoder-frame f)) #())
  nil)

;; stb_vorbis.c:4271 stb_vorbis_close
(declaim (ftype (function ((or null decoder)) (values null &optional)) stb-vorbis-close))
(defun stb-vorbis-close (f)
  (when (and f (not (decoder-closed-p f))) (vorbis-deinit f))
  nil)

;; stb_vorbis.c:4278 vorbis_init
(declaim (ftype (function (octets idx idx boolean) (values decoder &optional)) vorbis-init))
(defun vorbis-init (data start end push-p)
  (%make-decoder :data data :origin start :limit end :push-p push-p))

;; stb_vorbis.c:4297 stb_vorbis_get_sample_offset
(declaim (ftype (function (decoder) (values (signed-byte 32) &optional)) stb-vorbis-get-sample-offset))
(defun stb-vorbis-get-sample-offset (f)
  (let ((at (decoder-sample-offset f)))
    (declare (type (integer -1 #xffffffff) at))
    (if (>= at #x80000000) (- at #x100000000) at)))

;; stb_vorbis.c:4305 stb_vorbis_get_info
(declaim (ftype (function (decoder) (values info &optional)) stb-vorbis-get-info))
(defun stb-vorbis-get-info (f)
  (decoder-info f))

;; stb_vorbis.c:4317 stb_vorbis_get_comment
(declaim (ftype (function (decoder) (values comments &optional)) stb-vorbis-get-comment))
(defun stb-vorbis-get-comment (f)
  (decoder-comments f))

;; stb_vorbis.c:4326 stb_vorbis_get_error
(declaim (ftype (function (decoder) (values (unsigned-byte 8) &optional)) stb-vorbis-get-error))
(defun stb-vorbis-get-error (f)
  (shiftf (decoder-error-code f) 0))

;; stb_vorbis.c:4341 stb_vorbis_flush_pushdata
(declaim (ftype (function (decoder) (values null &optional)) stb-vorbis-flush-pushdata))
(defun stb-vorbis-flush-pushdata (f)
  (when (check-api f t)
    (setf (decoder-previous-length f) 0 (decoder-probe-count f) 0
          (decoder-discard f) 0 (decoder-sample-offset f) -1 (decoder-sample-position f) 0
          (decoder-first-p f) nil (decoder-resync-p f) t
          (decoder-buffer-start f) 0 (decoder-buffer-end f) 0))
  nil)

;; stb_vorbis.c:4353 vorbis_search_for_page_pushdata
(declaim (ftype (function (decoder octets idx idx) (values idx &optional)) vorbis-search-for-page-pushdata))
(defun vorbis-search-for-page-pushdata (f data start end)
  (let ((probes (decoder-probes f)) (count (decoder-probe-count f)) (limit end))
    (declare (type simple-vector probes) (type (integer 0 4) count) (type idx limit))
    (loop :for i :of-type fixnum :below count :do
      (let ((probe (svref probes i)))
        (declare (type crc-probe probe))
        (setf (crc-probe-start probe) start)))
    (when (< count (length probes))
      (when (< (- end start) 4) (return-from vorbis-search-for-page-pushdata 0))
      (decf limit 3)
      (loop :for i :of-type idx :from start :below limit :when (capture-pattern data i) :do
        (when (or (>= (+ i 26) limit) (>= (+ i 27 (aref data (+ i 26))) limit))
          (setf limit i)
          (loop-finish))
        (let* ((p (svref probes count)) (laces (+ i 27)) (n (aref data (+ i 26)))
               (total (+ n 27 (loop :for j :of-type fixnum :below n
                                    :sum (aref data (+ laces j)) :into sum :of-type fixnum
                                    :finally (return sum))))
               (crc 0))
          (declare (type crc-probe p) (type idx laces) (type (unsigned-byte 8) n)
                   (type small total) (type u32 crc))
          (loop :for j :of-type fixnum :below 26 :do
            (setf crc (crc32-update crc (if (< j 22) (aref data (+ i j)) 0))))
          (setf (crc-probe-start p) (+ i 26) (crc-probe-remaining p) (- total 26)
                (crc-probe-crc p) crc (crc-probe-goal p) (get32 data (+ i 22))
                (crc-probe-sample p) (if (or (= n 0) (= (aref data (+ laces n -1)) 255)
                                              (= (get32 data (+ i 6)) #xffffffff))
                                        -1 (get32 data (+ i 6))))
          (incf count)
          (when (= count (length probes)) (loop-finish)))))
    (loop :with i :of-type fixnum := 0 :while (< i count) :do
      (let* ((p (svref probes i)) (at (crc-probe-start p))
             (n (clamp (- limit at) 0 (crc-probe-remaining p))) (crc (crc-probe-crc p)))
        (declare (type crc-probe p) (type idx at) (type small n) (type u32 crc))
        (loop :for j :of-type fixnum :from at :below (+ at n) :do
          (setf crc (crc32-update crc (aref data j))))
        (setf (crc-probe-crc p) crc)
        (decf (crc-probe-remaining p) n)
        (cond ((plusp (crc-probe-remaining p)) (incf i))
              ((= crc (crc-probe-goal p))
               (setf (decoder-resync-p f) nil (decoder-probe-count f) 0
                     (decoder-sample-offset f) (crc-probe-sample p)
                     (ogg-segment (decoder-ogg f)) 0 (ogg-segments (decoder-ogg f)) 0
                     (ogg-flags (decoder-ogg f)) 0)
               (return-from vorbis-search-for-page-pushdata (- (+ at n) start)))
              (t (decf count) (rotatef (svref probes i) (svref probes count))))))
    (setf (decoder-probe-count f) count)
    (- limit start)))

;; stb_vorbis.c:4444 stb_vorbis_decode_frame_pushdata
(declaim (ftype (function (decoder octets &key (:start idx) (:end idx)) (values frame &optional)) stb-vorbis-decode-frame-pushdata))
(defun stb-vorbis-decode-frame-pushdata (f data &key (start 0) (end (length data)))
  "Feed one chunk and return a borrowed FRAME. Advance by FRAME-BYTES-CONSUMED;
when that is zero, retry from the same byte with more input."
  (unless (<= start end (length data)) (cl:error 'vorbis-error :code 10))
  (let ((frame (decoder-frame f)) (state (decoder-ogg f)) (layout (decoder-layout f)))
    (declare (type frame frame) (type ogg state) (type layout layout))
    (setf (frame-count frame) 0 (frame-start frame) 0 (frame-bytes-consumed frame) 0 (decoder-consumed f) 0)
    (when (check-api f t)
      (let ((used 0))
        (declare (type idx used))
        (cond ((decoder-resync-p f) (setf used (vorbis-search-for-page-pushdata f data start end)))
              (t
               (setf (decoder-error-code f) 0 (ogg-offset state) start)
               (let ((result (unwind-protect
                                  (catch 'vorbis-failure
                                    (when (maybe-start-packet f data start end)
                                      (vorbis-decode-initial f layout)
                                      (vorbis-decode-packet f layout)))
                               (setf (bit-reader-data (decoder-reader f)) +empty-octets+))))
                 (declare (type (or null frame (unsigned-byte 8)) result))
                 (typecase result
                   ((or null frame (eql 35)) (setf used (- (ogg-offset state) start)))
                   (t (setf (decoder-error-code f) result)
                      (when (and (/= result 1) (> (ogg-offset state) start))
                        (stb-vorbis-flush-pushdata f) (setf used 1)))))))
        (setf (frame-bytes-consumed frame) used (decoder-consumed f) used)))
    frame))

;; stb_vorbis.c:4514 stb_vorbis_open_pushdata
(declaim (ftype (function (octets &key (:start idx) (:end idx)) (values decoder &optional)) stb-vorbis-open-pushdata))
(defun stb-vorbis-open-pushdata (data &key (start 0) (end (length data)))
  "Open with an initial chunk; PUSHDATA-CONSUMED gives the consumed byte count.
On VORBIS-ERROR code 1, retry from START with a larger chunk."
  (unless (<= start end (length data)) (cl:error 'vorbis-error :code 10))
  (let ((result (catch 'vorbis-failure (start-decoder (vorbis-init +empty-octets+ 0 0 t) data start end))))
    (declare (type (or decoder (unsigned-byte 8)) result))
    (when (integerp result) (cl:error 'vorbis-error :code (if (= result 21) 20 result)))
    (setf (decoder-consumed result) (- (ogg-offset (decoder-ogg result)) start)
          (bit-reader-data (decoder-reader result)) +empty-octets+)
    result))

;; stb_vorbis.c:4545 stb_vorbis_get_file_offset
(declaim (ftype (function (decoder) (values idx &optional)) stb-vorbis-get-file-offset))
(defun stb-vorbis-get-file-offset (f)
  (if (decoder-push-p f) 0 (- (ogg-offset (decoder-ogg f)) (decoder-origin f))))

;; stb_vorbis.c:4561 vorbis_find_page
(declaim (ftype (function (octets idx idx) (values (or null idx) &optional)) vorbis-find-page))
(defun vorbis-find-page (data from end)
  (loop :for at :of-type idx :from from :to (- end 27)
        :for next :of-type (or null idx) := (ogg-page-end data at end)
        :when next :do
          (let ((crc 0) (check-start (+ at 22)) (check-end (+ at 26)))
            (declare (type u32 crc) (type idx check-start check-end))
            (loop :for i :of-type idx :from at :below next :do
              (setf crc (crc32-update crc (if (<= check-start i (1- check-end)) 0 (aref data i)))))
            (when (= crc (get32 data check-start)) (return at)))))

;; stb_vorbis.c:4643 get_seek_page_info
(declaim (ftype (function (octets idx idx) (values (or null probed-page) &optional)) get-seek-page-info))
(defun get-seek-page-info (data at end)
  (let ((next (ogg-page-end data at end)))
    (declare (type (or null idx) next))
    (when next (make-probed-page :start at :end next :sample (get32 data (+ at 6))))))

;; stb_vorbis.c:4675 go_to_page_before
(declaim (ftype (function (octets idx idx idx) (values (or null idx) &optional)) go-to-page-before))
(defun go-to-page-before (data first limit end)
  (loop :with from :of-type idx := (max first (- limit 65536))
        :for at :of-type (or null idx) := (vorbis-find-page data from end)
        :while (and at (< at limit)) :do
          (let ((next (ogg-page-end data at end)))
            (declare (type idx next))
            (when (>= next limit) (return at))
            (setf from next))))

;; stb_vorbis.c:4700 seek_to_sample_coarse
(declaim (ftype (function (decoder u32) (values boolean &optional)) seek-to-sample-coarse))
(defun seek-to-sample-coarse (f target)
  (let* ((trs (decoder-transforms f)) (n0 (transform-n (svref trs 0))) (n1 (transform-n (svref trs 1)))
         (limit (max 0 (- target (ash (- n1 n0) -2))))
         (data (decoder-data f)) (end (decoder-limit f)) (state (decoder-ogg f))
         (first (ogg-page (decoder-audio-start f)))
         (left (get-seek-page-info data first end))
         (right (get-seek-page-info data (decoder-last-page f) end)))
    (declare (type simple-vector trs) (type small n0 n1) (type u32 limit)
             (type octets data) (type idx end first) (type ogg state)
             (type (or null probed-page) left right))
    (unless (and left right) (return-from seek-to-sample-coarse (stb-vorbis-seek-start f)))
    (loop :while (and left (= (probed-page-sample left) #xffffffff)) :do
      (setf left (get-seek-page-info data (probed-page-end left) end)))
    (unless (and left (> limit (probed-page-sample left)))
      (return-from seek-to-sample-coarse (stb-vorbis-seek-start f)))
    (loop :with offset :of-type double-float := 0d0
          :with bytes-per-sample :of-type double-float := 0d0
          :with last-probe :of-type u32 := 0
          :for probe :of-type idx :from 0
          :for low :of-type idx := (probed-page-end left)
          :for high :of-type idx := (probed-page-start right)
          :for delta :of-type fixnum := (- high low)
          :while (plusp delta) :do
            (let* ((at (cond ((<= delta 65536) low)
                             ((>= probe 2) (+ low (ash delta -1) -32768))
                             (t
                              (if (zerop probe)
                                  (setf bytes-per-sample (/ (float (- (probed-page-end right) (probed-page-start left)) 1d0)
                                                           (max 1 (probed-page-sample right)))
                                        offset (+ (probed-page-start left) (* bytes-per-sample (- limit (probed-page-sample left)))))
                                  (let ((difference (* bytes-per-sample (- limit last-probe))))
                                    (declare (type double-float difference))
                                    (incf offset (* 2d0 (if (minusp difference) (min -8000d0 difference) (max 8000d0 difference))))))
                              (truncate (clamp offset (float low 1d0) (float (- high 65536) 1d0))))))
                   (page (if (<= delta 65536) at (vorbis-find-page data at end)))
                   (mid (when page (get-seek-page-info data page end))))
              (declare (type idx at) (type (or null idx) page) (type (or null probed-page) mid))
              (loop :while (and mid (= (probed-page-sample mid) #xffffffff) (< (probed-page-start mid) high)) :do
                (setf mid (get-seek-page-info data (probed-page-end mid) end)))
              (unless mid (loop-finish))
              (setf last-probe (probed-page-sample mid))
              (cond ((>= (probed-page-start mid) high) (when (or (>= probe 2) (<= delta 65536)) (loop-finish)))
                    ((> last-probe limit) (setf right mid))
                    (t (setf left mid)))))
    (let ((result
            (catch 'vorbis-failure
              (setf (ogg-offset state) (probed-page-start left))
              (start-page f state data end)
              (loop :with last :of-type (integer -1 254) := (ogg-known state)
                    :while (>= last 0) :do
                      (let* ((laces (ogg-laces state))
                             (seg (loop :for i :of-type (integer 0 254) :downfrom last :above 0
                                        :when (< (aref laces (1- i)) 255) :return i :finally (return 0))))
                        (declare (type octets laces) (type (integer 0 254) seg))
                        (when (or (plusp seg) (not (logbitp 0 (ogg-flags state))))
                          (setf (ogg-segment state) seg (decoder-first-p f) nil
                                (decoder-discard f) 0 (decoder-previous-length f) 0
                                (decoder-sample-offset f) -1 (decoder-buffer-start f) 0 (decoder-buffer-end f) 0)
                          (loop :for i :of-type fixnum :below seg :do (skip state (aref laces i) end 10))
                          (return (vorbis-pump-first-frame f)))
                        (let ((page (go-to-page-before data first (ogg-page state) end)))
                          (declare (type (or null idx) page))
                          (unless page (return nil))
                          (setf (ogg-offset state) page)
                          (start-page f state data end)
                          (setf last (1- (ogg-segments state)))))))))
      (declare (type (or boolean (unsigned-byte 8)) result))
      (when (and (eq result t) (<= 0 (decoder-sample-offset f) target))
        (setf (decoder-sample-position f) (decoder-sample-offset f))
        (return-from seek-to-sample-coarse t)))
    (stb-vorbis-seek-start f)))

;; stb_vorbis.c:4855 peek_decode_initial
(declaim (ftype (function (decoder layout) (values boolean &optional)) peek-decode-initial))
(defun peek-decode-initial (f layout)
  (let ((state (decoder-ogg f)) (saved (decoder-seek-cursor f)))
    (declare (type ogg state saved))
    (set-file-offset saved state)
    (unwind-protect (next-audio-packet f layout)
      (set-file-offset state saved))))

;; stb_vorbis.c:4880 stb_vorbis_seek_frame
(declaim (ftype (function (decoder u32) (values boolean &optional)) stb-vorbis-seek-frame))
(defun stb-vorbis-seek-frame (f sample-number)
  "Position the pull decoder so the next frame contains SAMPLE-NUMBER."
  (unless (check-api f nil) (return-from stb-vorbis-seek-frame nil))
  (let ((length (stb-vorbis-stream-length-in-samples f)))
    (declare (type u32 length))
    (cond ((zerop length) (setf (decoder-error-code f) 7) nil)
          ((> sample-number length) (setf (decoder-error-code f) 11) nil)
          ((not (seek-to-sample-coarse f sample-number)) (setf (decoder-error-code f) 37) nil)
          (t
           (let* ((layout (decoder-layout f))
                  (max-frame (* 2 (info-max-frame-size (decoder-info f))))
                  (result
                    (catch 'vorbis-failure
                      (loop :for at :of-type u32 := (decoder-sample-position f)
                            :when (= at sample-number) :return t :do
                              (unless (peek-decode-initial f layout) (return nil))
                              (let* ((n (- (layout-right layout) (layout-left layout)))
                                     (count (- n (min n (decoder-discard f))))
                                     (next (min length (+ at count))))
                                (declare (type small n count) (type u32 next))
                                (when (> next sample-number) (return t))
                                (unless (next-audio-packet f layout) (return nil))
                                (if (> (+ next max-frame) sample-number)
                                    (vorbis-decode-packet f layout)
                                    (setf (decoder-previous-length f) 0 (decoder-discard f) 0
                                          (decoder-sample-offset f) next))
                                (setf (decoder-sample-position f) next
                                      (decoder-buffer-start f) 0 (decoder-buffer-end f) 0))))))
             (declare (type layout layout) (type small max-frame)
                      (type (or boolean (unsigned-byte 8)) result))
             (if (eq result t) t
                 (progn (setf (decoder-error-code f) 37) nil)))))))

;; stb_vorbis.c:4919 stb_vorbis_seek
(declaim (ftype (function (decoder u32) (values boolean &optional)) stb-vorbis-seek))
(defun stb-vorbis-seek (f sample-number)
  "Position subsequent sample reads at exactly SAMPLE-NUMBER."
  (when (stb-vorbis-seek-frame f sample-number)
    (let ((start (decoder-sample-position f)))
      (declare (type u32 start))
      (when (< start sample-number)
        (unless (stb-vorbis-get-frame-float f) (return-from stb-vorbis-seek nil))
        (incf (decoder-buffer-start f) (- sample-number start))))
    t))

;; stb_vorbis.c:4936 stb_vorbis_seek_start
(declaim (ftype (function (decoder) (values boolean &optional)) stb-vorbis-seek-start))
(defun stb-vorbis-seek-start (f)
  (unless (check-api f nil) (return-from stb-vorbis-seek-start nil))
  (set-file-offset (decoder-ogg f) (decoder-audio-start f))
  (setf (decoder-previous-length f) 0 (decoder-first-p f) t (decoder-discard f) 0
        (decoder-sample-offset f) -1 (decoder-sample-position f) 0
        (decoder-buffer-start f) 0 (decoder-buffer-end f) 0)
  (vorbis-pump-first-frame f))

;; stb_vorbis.c:4946 stb_vorbis_stream_length_in_samples
(declaim (ftype (function (decoder) (values u32 &optional)) stb-vorbis-stream-length-in-samples))
(defun stb-vorbis-stream-length-in-samples (f)
  (unless (check-api f nil) (return-from stb-vorbis-stream-length-in-samples 0))
  (when (minusp (decoder-total-samples f))
    (let* ((data (decoder-data f)) (end (decoder-limit f))
           (from (max (decoder-origin f) (- end 65536)))
           (page nil))
      (declare (type octets data) (type idx end from) (type (or null idx) page))
      (loop :for at :of-type (or null idx) := (vorbis-find-page data from end) :while at :do
        (setf page at)
        (when (logbitp 2 (aref data (+ at 5))) (loop-finish))
        (setf from (ogg-page-end data at end)))
      (setf (decoder-total-samples f)
            (if page
                (let ((lo (get32 data (+ page 6))) (hi (get32 data (+ page 10))))
                  (declare (type u32 lo hi))
                  (setf (decoder-last-page f) page)
                  (cond ((and (= lo #xffffffff) (= hi #xffffffff)) #xffffffff)
                        ((plusp hi) #xfffffffe) (t lo)))
                #xffffffff))))
  (if (= (decoder-total-samples f) #xffffffff)
      (progn (setf (decoder-error-code f) 36) 0)
      (decoder-total-samples f)))

;; stb_vorbis.c:5021 stb_vorbis_stream_length_in_seconds
(declaim (ftype (function (decoder) (values single-float &optional)) stb-vorbis-stream-length-in-seconds))
(defun stb-vorbis-stream-length-in-seconds (f)
  (/ (float (stb-vorbis-stream-length-in-samples f) 1f0) (float (info-sample-rate (decoder-info f)) 1f0)))

;; stb_vorbis.c:5028 stb_vorbis_get_frame_float
(declaim (ftype (function (decoder) (values (or null frame) &optional)) stb-vorbis-get-frame-float))
(defun stb-vorbis-get-frame-float (f)
  "Decode one frame, or return NIL at EOF or on error. The result and its planar
buffers are borrowed; valid samples start at FRAME-START and number FRAME-COUNT."
  (unless (check-api f nil) (return-from stb-vorbis-get-frame-float nil))
  (let* ((layout (decoder-layout f))
         (result (catch 'vorbis-failure
                   (when (next-audio-packet f layout) (vorbis-decode-packet f layout)))))
    (declare (type layout layout) (type (or null frame (unsigned-byte 8)) result))
    (typecase result
      (frame result)
      (t (when result (setf (decoder-error-code f) result))
         (setf (decoder-buffer-start f) 0 (decoder-buffer-end f) 0)
         nil))))

;; stb_vorbis.c:5052 stb_vorbis_open_file_section
(declaim (ftype (function (stream idx &key (:close-on-close boolean)) (values decoder &optional)) stb-vorbis-open-file-section))
(defun stb-vorbis-open-file-section (stream length &key (close-on-close nil))
  "Buffer LENGTH bytes from the current position of a binary input stream."
  (let ((success nil))
    (declare (type boolean success))
    (unwind-protect
         (let* ((data (make-array length :element-type '(unsigned-byte 8)))
                (end (read-sequence data stream))
                (f (stb-vorbis-open-memory data :end end)))
           (declare (type octets data) (type idx end) (type decoder f))
           (when close-on-close (setf (decoder-stream f) stream))
           (setf success t)
           f)
      (when (and close-on-close (not success)) (close stream)))))

;; stb_vorbis.c:5073 stb_vorbis_open_file
(declaim (ftype (function (stream &key (:close-on-close boolean)) (values decoder &optional)) stb-vorbis-open-file))
(defun stb-vorbis-open-file (stream &key (close-on-close nil))
  (let ((length (file-length stream)) (start (file-position stream)))
    (declare (type (or null (integer 0 *)) length start))
    (let ((remaining (when (and (typep length 'fixnum) (typep start 'fixnum)) (- length start))))
      (declare (type (or null fixnum) remaining))
      (unless (typep remaining 'idx)
        (when close-on-close (close stream))
        (cl:error 'vorbis-error :code 7))
      (stb-vorbis-open-file-section stream remaining :close-on-close close-on-close))))

;; stb_vorbis.c:5083 stb_vorbis_open_filename
(declaim (ftype (function ((or string pathname)) (values decoder &optional)) stb-vorbis-open-filename))
(defun stb-vorbis-open-filename (path)
  (with-open-file (stream path :direction :input :element-type '(unsigned-byte 8) :if-does-not-exist nil)
    (unless stream (cl:error 'vorbis-error :code 6))
    (stb-vorbis-open-file stream)))

;; stb_vorbis.c:5099 stb_vorbis_open_memory
(declaim (ftype (function (octets &key (:start idx) (:end idx)) (values decoder &optional)) stb-vorbis-open-memory))
(defun stb-vorbis-open-memory (data &key (start 0) (end (length data)))
  "Open a complete Ogg/Vorbis stream without copying DATA. Do not mutate DATA
while the decoder is open. Setup failures signal VORBIS-ERROR."
  (unless (<= start end (length data)) (cl:error 'vorbis-error :code 10))
  (let ((result (catch 'vorbis-failure
                  (start-decoder (vorbis-init data start end nil) data start end))))
    (declare (type (or decoder (unsigned-byte 8)) result))
    (when (integerp result) (cl:error 'vorbis-error :code result))
    (vorbis-pump-first-frame result)
    result))

;; stb_vorbis.c:5165 copy_samples
(declaim (ftype (function (shorts idx floats small idx) (values null &optional)) copy-samples))
(defun copy-samples (dest at src from count)
  (loop :for i :of-type idx :from at :below (+ at count)
        :for j :of-type small :from from :do
          (setf (aref dest i) (float-to-short (aref src j))))
  nil)

;; stb_vorbis.c:5178 compute_samples
(declaim (ftype (function (shorts idx simple-vector channel-count (integer 1 3) small idx) (values null &optional)) compute-samples))
(defun compute-samples (dest at buffers channels mask from count)
  (loop :for i :of-type idx :from at :below (+ at count)
        :for j :of-type small :from from :do
          (setf (aref dest i) (float-to-short (mix-short-channel buffers channels mask j))))
  nil)

;; stb_vorbis.c:5204 compute_stereo_samples
(declaim (ftype (function (shorts idx simple-vector channel-count small idx) (values null &optional)) compute-stereo-samples))
(defun compute-stereo-samples (dest at buffers channels from count)
  (loop :for k :of-type idx :below count :for i :of-type idx :from at :by 2
        :for j :of-type small :from from :do
          (setf (aref dest i) (float-to-short (mix-short-channel buffers channels 1 j))
                (aref dest (1+ i)) (float-to-short (mix-short-channel buffers channels 2 j))))
  nil)

;; stb_vorbis.c:5244 convert_samples_short
(declaim (ftype (function (decoder simple-vector small idx idx channel-count) (values null &optional)) convert-samples-short))
(defun convert-samples-short (f destination from at count channels)
  (let ((buffers (decoder-buffers f)) (source-count (info-channels (decoder-info f))))
    (declare (type simple-vector buffers) (type channel-count source-count))
    (loop :for c :of-type (integer 0 16) :below channels
          :for dest :of-type shorts := (svref destination c) :do
            (cond ((and (/= channels source-count) (<= channels 2) (<= source-count 6))
                   (compute-samples dest at buffers source-count (if (= channels 1) 3 (ash 1 c)) from count))
                  ((< c source-count) (copy-samples dest at (svref buffers c) from count))
                  (t (fill dest 0 :start at :end (+ at count))))))
  nil)

;; stb_vorbis.c:5260 stb_vorbis_get_frame_short
(declaim (ftype (function (decoder simple-vector &optional channel-count idx) (values idx &optional)) stb-vorbis-get-frame-short))
(defun stb-vorbis-get-frame-short (f dest &optional (channels (length dest)) (samples (planar-capacity dest channels)))
  (let* ((frame (stb-vorbis-get-frame-float f)) (n (if frame (min (frame-count frame) samples (planar-capacity dest channels)) 0)))
    (declare (type (or null frame) frame) (type idx n))
    (when (and frame (plusp n)) (convert-samples-short f dest (frame-start frame) 0 n channels))
    n))

;; stb_vorbis.c:5270 convert_channels_short_interleaved
(declaim (ftype (function (decoder shorts small idx idx channel-count) (values null &optional)) convert-channels-short-interleaved))
(defun convert-channels-short-interleaved (f dest from offset count channels)
  (let* ((buffers (decoder-buffers f)) (source-count (info-channels (decoder-info f)))
         (at (* channels offset)))
    (declare (type simple-vector buffers) (type channel-count source-count) (type idx at))
    (cond ((and (= channels 2) (/= channels source-count) (<= source-count 6))
           (compute-stereo-samples dest at buffers source-count from count))
          ((and (= channels 1) (/= channels source-count) (<= source-count 6))
           (compute-samples dest at buffers source-count 3 from count))
          (t
           (loop :for k :of-type idx :below count :for j :of-type small :from from
                 :for i :of-type idx :from at :by channels :do
                   (loop :for c :of-type (integer 0 16) :below channels :do
                     (setf (aref dest (+ i c))
                           (if (< c source-count) (float-to-short (aref (the floats (svref buffers c)) j)) 0)))))))
  nil)

;; stb_vorbis.c:5296 stb_vorbis_get_frame_short_interleaved
(declaim (ftype (function (decoder channel-count shorts &optional idx) (values idx &optional)) stb-vorbis-get-frame-short-interleaved))
(defun stb-vorbis-get-frame-short-interleaved (f channels dest &optional (size (length dest)))
  (let* ((frame (stb-vorbis-get-frame-float f)) (n (if frame (min (frame-count frame) (truncate (min size (length dest)) channels)) 0)))
    (declare (type (or null frame) frame) (type idx n))
    (when (and frame (plusp n)) (convert-channels-short-interleaved f dest (frame-start frame) 0 n channels))
    n))

;; stb_vorbis.c:5309 stb_vorbis_get_samples_short_interleaved
(declaim (ftype (function (decoder channel-count shorts &optional idx) (values idx &optional)) stb-vorbis-get-samples-short-interleaved))
(defun stb-vorbis-get-samples-short-interleaved (f channels dest &optional (size (length dest)))
  (read-samples f dest channels (truncate (min size (length dest)) channels) t t))

;; stb_vorbis.c:5328 stb_vorbis_get_samples_short
(declaim (ftype (function (decoder simple-vector &optional channel-count idx) (values idx &optional)) stb-vorbis-get-samples-short))
(defun stb-vorbis-get-samples-short (f dest &optional (channels (length dest)) (samples (planar-capacity dest channels)))
  (read-samples f dest channels (min samples (planar-capacity dest channels)) t nil))

;; stb_vorbis.c:5346 stb_vorbis_decode_filename
(declaim (ftype (function ((or string pathname)) (values pcm &optional)) stb-vorbis-decode-filename))
(defun stb-vorbis-decode-filename (path)
  (let ((f (stb-vorbis-open-filename path)))
    (declare (type decoder f))
    (unwind-protect (decode-all f) (stb-vorbis-close f))))

;; stb_vorbis.c:5386 stb_vorbis_decode_memory
(declaim (ftype (function (octets &key (:start idx) (:end idx)) (values pcm &optional)) stb-vorbis-decode-memory))
(defun stb-vorbis-decode-memory (data &key (start 0) (end (length data)))
  (let ((f (stb-vorbis-open-memory data :start start :end end)))
    (declare (type decoder f))
    (unwind-protect (decode-all f) (stb-vorbis-close f))))

;; stb_vorbis.c:5426 stb_vorbis_get_samples_float_interleaved
(declaim (ftype (function (decoder channel-count floats &optional idx) (values idx &optional)) stb-vorbis-get-samples-float-interleaved))
(defun stb-vorbis-get-samples-float-interleaved (f channels dest &optional (size (length dest)))
  (read-samples f dest channels (truncate (min size (length dest)) channels) nil t))

;; stb_vorbis.c:5453 stb_vorbis_get_samples_float
(declaim (ftype (function (decoder simple-vector &optional channel-count idx) (values idx &optional)) stb-vorbis-get-samples-float))
(defun stb-vorbis-get-samples-float (f dest &optional (channels (length dest)) (samples (planar-capacity dest channels)))
  (read-samples f dest channels (min samples (planar-capacity dest channels)) nil nil))
