(defpackage #:cl-stb-vorbis/test
  (:use #:cl #:alexandria #:parachute)
  (:shadowing-import-from #:alexandria #:featurep #:of-type)
  (:local-nicknames (#:v #:cl-stb-vorbis)))

(in-package #:cl-stb-vorbis/test)

(define-test suite)

(declaim (ftype (function () (values list &optional)) reference-definitions))
(defun reference-definitions ()
  (let ((reference (asdf:system-relative-pathname "cl-stb-vorbis" "test/reference.c"))
        (markers (ppcre:create-scanner "(?m)^#[ \\t]+([0-9]+)[ \\t]+\"([^\"]+)\"[^\\n]*\\n"))
        (definition (ppcre:create-scanner
                     "(?m)^[A-Za-z_]\\w*(?:[ \\t]+[A-Za-z_]\\w*)*[ \\t*]+([A-Za-z_]\\w*)[ \\t]*\\([^{};]*?\\)\\s*\\{"))
        (allocation-functions '("make_block_array" "setup_malloc" "setup_free"
                                "setup_temp_malloc" "setup_temp_free" "vorbis_alloc")))
    (declare (type pathname reference) (type function markers definition) (type list allocation-functions))
    ;; Preprocess the same translation unit as the CFFI reference. Compiler
    ;; line markers select the system stb file and preserve its original lines.
    (uiop:with-temporary-file (:pathname preprocessed :type "i")
      (cffi-toolchain:cc-compile preprocessed (list reference) '("-std=gnu99" "-E"))
      (let ((text (uiop:read-file-string preprocessed)) (result nil))
        (declare (type string text) (type list result))
        (loop :for bounds :of-type list :on (ppcre:all-matches markers text) :by #'cddr
              :for start :of-type fixnum := (first bounds)
              :for end :of-type fixnum := (second bounds)
              :for next :of-type fixnum := (or (third bounds) (length text)) :do
                (ppcre:register-groups-bind (line path) (markers text :start start :end end)
                  (when (and (not (char= (char path 0) #\<))
                             (string= (file-namestring path) "stb_vorbis.c"))
                    (loop :with base-line :of-type fixnum := (parse-integer line)
                          :for span :of-type list :on (ppcre:all-matches definition text :start end :end next) :by #'cddr
                          :for match :of-type fixnum := (first span) :do
                            (ppcre:register-groups-bind (name) (definition text :start match :end (second span))
                              (unless (member name allocation-functions :test #'string=)
                                (push (list (+ base-line (count #\Newline text :start end :end match))
                                            name (substitute #\- #\_ name)) result)))))))
        (nreverse result)))))

(define-test source-function-correspondence
  :parent suite
  (let* ((source (uiop:read-file-string (asdf:system-relative-pathname "cl-stb-vorbis" "package.lisp")))
         (annotations (ppcre:create-scanner
                       "(?m)^;; stb_vorbis\\.c:([0-9]+) ([A-Za-z_]\\w*)\\n\\(declaim \\(ftype [^;]*?\\n\\(defun ([A-Za-z0-9-]+)[ \\t]"))
         (expected (reference-definitions))
         (actual (loop :for bounds :of-type list :on (ppcre:all-matches annotations source) :by #'cddr
                       :collect (ppcre:register-groups-bind (line c-name lisp-name)
                                    (annotations source :start (first bounds) :end (second bounds))
                                  (list (parse-integer line) c-name lisp-name)))))
    (declare (type string source) (type function annotations) (type list expected actual))
    (true expected "The system stb_vorbis.c contains active definitions")
    (is equal expected actual "Original line numbers, C names and Lisp names in source order")
    (let ((*package* (find-package :cl-stb-vorbis))
          (*read-eval* nil)
          (declared (make-hash-table :test 'equal)))
      (with-input-from-string (stream source)
        (let ((missing
                (loop :for form := (read stream nil stream) :until (eq form stream)
                      :when (and (consp form) (eq (first form) 'declaim)) :do
                        (dolist (declaration (rest form))
                          (when (eq (first declaration) 'ftype)
                            (dolist (name (cddr declaration))
                              (setf (gethash name declared) t))))
                      :when (and (consp form) (eq (first form) 'defun)
                                 (not (gethash (second form) declared)))
                        :collect (second form))))
          (is equal nil missing "Every Lisp DEFUN has a prior FTYPE declaration"))))))

(cffi:defcfun ("stb_vorbis_open_memory" c-open) :pointer
  (data :pointer) (length :int) (error :pointer) (allocation :pointer))
(cffi:defcfun ("stb_vorbis_close" c-close) :void (f :pointer))
(cffi:defcfun ("stb_vorbis_get_error" c-error) :int (f :pointer))
(cffi:defcfun ("stb_vorbis_get_file_offset" c-offset) :uint (f :pointer))
(cffi:defcfun ("stb_vorbis_get_sample_offset" c-sample-offset) :int (f :pointer))
(cffi:defcfun ("reference_channels" c-channels) :int (f :pointer))
(cffi:defcfun ("reference_sample_rate" c-rate) :uint (f :pointer))
(cffi:defcfun ("reference_max_frame_size" c-max-frame) :int (f :pointer))
(cffi:defcfun ("reference_vendor" c-vendor) :string (f :pointer))
(cffi:defcfun ("reference_comment_count" c-comment-count) :int (f :pointer))
(cffi:defcfun ("reference_comment" c-comment) :string (f :pointer) (i :int))
(cffi:defcfun ("stb_vorbis_stream_length_in_samples" c-length) :uint (f :pointer))
(cffi:defcfun ("stb_vorbis_stream_length_in_seconds" c-seconds) :float (f :pointer))
(cffi:defcfun ("stb_vorbis_get_frame_float" c-frame) :int (f :pointer) (channels :pointer) (data :pointer))
(cffi:defcfun ("stb_vorbis_get_frame_short_interleaved" c-short-frame) :int
  (f :pointer) (channels :int) (data :pointer) (length :int))
(cffi:defcfun ("stb_vorbis_get_frame_short" c-planar-short-frame) :int
  (f :pointer) (channels :int) (data :pointer) (length :int))
(cffi:defcfun ("stb_vorbis_get_samples_float_interleaved" c-floats) :int
  (f :pointer) (channels :int) (data :pointer) (length :int))
(cffi:defcfun ("stb_vorbis_get_samples_float" c-planar-floats) :int
  (f :pointer) (channels :int) (data :pointer) (length :int))
(cffi:defcfun ("stb_vorbis_get_samples_short_interleaved" c-shorts) :int
  (f :pointer) (channels :int) (data :pointer) (length :int))
(cffi:defcfun ("stb_vorbis_get_samples_short" c-planar-shorts) :int
  (f :pointer) (channels :int) (data :pointer) (length :int))
(cffi:defcfun ("stb_vorbis_seek" c-seek) :int (f :pointer) (sample :uint))
(cffi:defcfun ("stb_vorbis_seek_frame" c-seek-frame) :int (f :pointer) (sample :uint))
(cffi:defcfun ("stb_vorbis_seek_start" c-seek-start) :int (f :pointer))
(cffi:defcfun ("stb_vorbis_open_pushdata" c-open-push) :pointer
  (data :pointer) (length :int) (used :pointer) (error :pointer) (allocation :pointer))
(cffi:defcfun ("stb_vorbis_decode_frame_pushdata" c-push) :int
  (f :pointer) (data :pointer) (length :int) (channels :pointer) (buffers :pointer) (samples :pointer))
(cffi:defcfun ("stb_vorbis_flush_pushdata" c-flush) :void (f :pointer))

(declaim (ftype (function (string) (values pathname &optional)) fixture-path))
(defun fixture-path (name)
  (asdf:system-relative-pathname "cl-stb-vorbis/test" (format nil "test/~A.ogg" name)))

(declaim (ftype (function (string) (values (simple-array (unsigned-byte 8) (*)) &optional)) fixture))
(defun fixture (name)
  (with-open-file (s (fixture-path name) :element-type '(unsigned-byte 8))
    (let ((bytes (make-array (file-length s) :element-type '(unsigned-byte 8))))
      (declare (type (simple-array (unsigned-byte 8) (*)) bytes))
      (assert (= (read-sequence bytes s) (length bytes)))
      bytes)))

(defmacro with-reference-input ((pointer bytes) &body body)
  (with-gensyms (data)
    `(let ((,data ,bytes))
       (declare (type (simple-array (unsigned-byte 8) (*)) ,data))
       (cffi:with-foreign-object (,pointer :uint8 (length ,data))
         (loop :for i :of-type fixnum :below (length ,data) :do
           (setf (cffi:mem-aref ,pointer :uint8 i) (aref ,data i)))
         ,@body))))

(defmacro with-decoders ((lisp c bytes &rest keys) &body body)
  (with-gensyms (data pointer error)
    `(let ((,data ,bytes))
       (declare (type (simple-array (unsigned-byte 8) (*)) ,data))
       (with-reference-input (,pointer ,data)
         (cffi:with-foreign-object (,error :int)
           (let ((,lisp (v:stb-vorbis-open-memory ,data ,@keys))
                 (,c (c-open ,pointer (length ,data) ,error (cffi:null-pointer))))
             (declare (type v:decoder ,lisp))
             (assert (not (cffi:null-pointer-p ,c)))
             (unwind-protect (progn ,@body) (v:stb-vorbis-close ,lisp) (c-close ,c))))))))

(declaim (ftype (function (string) (values (simple-array (unsigned-byte 8) (*)) &optional)) ascii))
(defun ascii (text)
  (map '(simple-array (unsigned-byte 8) (*)) #'char-code text))

(declaim (ftype (function ((simple-array single-float (*)) t fixnum fixnum)
                         (values single-float &optional)) float-delta))
(defun float-delta (data reference start count)
  (loop :with delta :of-type single-float := 0f0
        :for i :of-type fixnum :below count :for at :of-type fixnum :from start :do
          (maxf delta (abs (- (aref data at) (cffi:mem-aref reference :float i))))
        :finally (return delta)))

(declaim (ftype (function ((simple-array (signed-byte 16) (*)) t fixnum) (values fixnum &optional)) short-delta))
(defun short-delta (data reference count)
  (loop :with delta :of-type fixnum := 0
        :for i :of-type fixnum :below count :do
          (maxf delta (abs (- (aref data i) (cffi:mem-aref reference :int16 i))))
        :finally (return delta)))

(declaim (ftype (function (v:frame t fixnum fixnum) (values single-float &optional)) frame-delta))
(defun frame-delta (frame pointer channels n)
  (loop :for c :of-type fixnum :below channels
        :for ref :of-type t := (cffi:mem-aref pointer :pointer c)
        :for data :of-type (simple-array single-float (*)) := (svref (v:frame-channels frame) c)
        :maximize (float-delta data ref (v:frame-start frame) n) :into delta :of-type single-float
        :finally (return delta)))

(define-test metadata-and-float-frames
  :parent suite
  ;; continued.ogg splits surround.ogg's setup packet and an audio packet across pages.
  (loop :for name :of-type string :in '("mono" "stereo" "surround" "continued") :do
    (with-decoders (f c (fixture name))
      (let* ((info (v:stb-vorbis-get-info f)) (comments (v:stb-vorbis-get-comment f)) (channels (v:info-channels info))
             (delta 0f0) (total 0) (shape t) (offsets t))
        (declare (type v:info info) (type v:comments comments) (type fixnum channels total)
                 (type single-float delta) (type boolean shape offsets))
        (is = (c-channels c) channels name)
        (is = (c-rate c) (v:info-sample-rate info) name)
        (is = (c-max-frame c) (v:info-max-frame-size info) name)
        (is equalp (ascii (c-vendor c)) (v:comments-vendor comments) name)
        (is equalp (loop :for i :of-type fixnum :below (c-comment-count c) :collect (ascii (c-comment c i)))
            (coerce (v:comments-list comments) 'list) name)
        (is = (c-length c) (v:stb-vorbis-stream-length-in-samples f) name)
        (is = (c-seconds c) (v:stb-vorbis-stream-length-in-seconds f) name)
        (is = (c-offset c) (v:stb-vorbis-get-file-offset f) name)
        (cffi:with-foreign-object (output :pointer)
          (loop :for n :of-type fixnum := (c-frame c (cffi:null-pointer) output)
                :for frame :of-type (or null v:frame) := (v:stb-vorbis-get-frame-float f) :do
                  (unless (= n (if frame (v:frame-count frame) 0)) (setf shape nil) (loop-finish))
                  (unless (= (c-offset c) (v:stb-vorbis-get-file-offset f)) (setf offsets nil))
                  (when (zerop n) (loop-finish))
                  (incf total n)
                  (maxf delta (frame-delta frame (cffi:mem-ref output :pointer) channels n))))
        (true shape name)
        (true offsets name)
        (is = (c-length c) total name)
        (is <= 3f-6 delta name)))))

(define-test integer-interleaved-and-complete-file
  :parent suite
  (loop :for name :of-type string :in '("mono" "stereo" "surround") :do
    (with-decoders (f c (fixture name))
      (let* ((decoded (v:stb-vorbis-decode-filename (fixture-path name)))
             (channels (c-channels c)) (size (* channels (c-length c)))
             (samples (v:pcm-samples decoded)))
        (declare (type v:pcm decoded) (type fixnum channels size)
                 (type (simple-array (signed-byte 16) (*)) samples))
        (is = channels (v:pcm-channels decoded))
        (is = (c-rate c) (v:pcm-sample-rate decoded))
        (is = size (length samples))
        (cffi:with-foreign-object (ref :int16 size)
          (is = (c-length c) (c-shorts c channels ref size))
          (is <= 1 (short-delta samples ref (min size (length samples))) name)))
      (loop :for channels :of-type fixnum :in '(2 8) :do
        (is = 1 (c-seek-start c)) (true (v:stb-vorbis-seek-start f))
        (let* ((size (+ 1 (* channels 311))) (out (make-array size :element-type '(signed-byte 16))))
          (declare (type fixnum size) (type (simple-array (signed-byte 16) (*)) out))
          (cffi:with-foreign-object (ref :int16 size)
            (let ((n (c-short-frame c channels ref size)))
              (declare (type fixnum n))
              (is = n (v:stb-vorbis-get-frame-short-interleaved f channels out))
              (is <= 1 (short-delta out ref (* n channels)) name))))))))

(define-test randomized-size-reads-and-seeking
  :parent suite
  (with-decoders (f c (fixture "stereo"))
    (let ((length (c-length c)) (out (make-array 333 :element-type 'single-float)))
      (declare (type fixnum length) (type (simple-array single-float (*)) out))
      (cffi:with-foreign-object (ref :float (length out))
        (loop :for at :of-type fixnum :in (list 0 1 63 511 4097 47999 50000 99914 (- length 5) length) :do
          (is = 1 (c-seek c at) (format nil "C seek to ~D" at))
          (true (v:stb-vorbis-seek f at) (format nil "CL seek to ~D" at))
          (loop :for size :of-type fixnum :in '(0 21 333 99) :do
            (let ((n (c-floats c 3 ref size)))
              (declare (type fixnum n))
              (is = n (v:stb-vorbis-get-samples-float-interleaved f 3 out size))
              (is <= 3f-6 (float-delta out ref 0 (* n 3)) (format nil "Seek to ~D, read ~D" at size)))))
        (is = 0 (c-seek c (1+ length)))
        (false (v:stb-vorbis-seek f (1+ length)))
        (is = (c-error c) (v:stb-vorbis-get-error f))
        (is = 0 (v:stb-vorbis-get-error f)))
      (cffi:with-foreign-object (ref :pointer)
        (loop :for at :of-type fixnum :in '(0 1 10000 99000) :do
          (is = 1 (c-seek-frame c at))
          (true (v:stb-vorbis-seek-frame f at))
          (let ((n (c-frame c (cffi:null-pointer) ref)) (frame (v:stb-vorbis-get-frame-float f)))
            (declare (type fixnum n) (type (or null v:frame) frame))
            (is = n (if frame (v:frame-count frame) 0))
            (when (and frame (= n (v:frame-count frame)))
              (is <= 3f-6 (frame-delta frame (cffi:mem-ref ref :pointer) 2 n)))))))))

(define-test planar-and-clipped-destinations
  :parent suite
  (with-decoders (f c (fixture "surround"))
    (cffi:with-foreign-objects ((ptrs :pointer 3) (a :float 79) (b :float 79) (z :float 79))
      (let ((out (vector (make-array 79 :element-type 'single-float) (make-array 79 :element-type 'single-float)
                         (make-array 79 :element-type 'single-float))))
        (declare (type simple-vector out))
        (setf (cffi:mem-aref ptrs :pointer 0) a (cffi:mem-aref ptrs :pointer 1) b (cffi:mem-aref ptrs :pointer 2) z)
        (is = (c-planar-floats c 3 ptrs 79) (v:stb-vorbis-get-samples-float f out 3 200))
        (loop :for channel :of-type fixnum :below 3
              :for ref :of-type t := (cffi:mem-aref ptrs :pointer channel)
              :for src :of-type (simple-array single-float (*)) := (svref out channel) :do
                (is <= 3f-6 (float-delta src ref 0 79)))))
    (cffi:with-foreign-objects ((ptrs :pointer) (ref :int16 303))
      (let* ((a (make-array 303 :element-type '(signed-byte 16))) (out (vector a)))
        (declare (type (simple-array (signed-byte 16) (*)) a) (type simple-vector out))
        (setf (cffi:mem-ref ptrs :pointer) ref)
        (is = (c-planar-shorts c 1 ptrs 303) (v:stb-vorbis-get-samples-short f out))
        (is <= 1 (short-delta a ref 303))
        (let ((n (c-planar-short-frame c 1 ptrs 303)))
          (declare (type fixnum n))
          (is = n (v:stb-vorbis-get-frame-short f out))
          (is <= 1 (short-delta a ref n)))))))

(define-test push-fragmentation-and-resynchronization
  :parent suite
  (let ((data (fixture "stereo")))
    (declare (type (simple-array (unsigned-byte 8) (*)) data))
    (with-reference-input (ptr data)
      (cffi:with-foreign-objects ((used :int) (error :int) (channels :int) (out :pointer) (samples :int))
        (let ((c (c-open-push ptr (length data) used error (cffi:null-pointer)))
              (f (v:stb-vorbis-open-pushdata data)))
          (declare (type v:decoder f))
          (assert (not (cffi:null-pointer-p c)))
          (unwind-protect
               (progn
                 (is = (cffi:mem-ref used :int) (v:decoder-consumed f))
                 (true (cffi:null-pointer-p (c-open-push ptr 17 used error (cffi:null-pointer))))
                 (is = 1 (cffi:mem-ref error :int))
                 (is = 1 (handler-case (progn (v:stb-vorbis-open-pushdata data :end 17) 0)
                           (v:vorbis-error (e) (v:vorbis-error-code e))))
                 (false (v:stb-vorbis-get-frame-float f))
                 (is = 2 (v:stb-vorbis-get-error f))
                 (loop :for flush :of-type boolean :in '(nil t) :do
                   (let ((index (v:decoder-consumed f)) (total 0) (delta 0f0) (ok t))
                     (declare (type fixnum index total) (type single-float delta) (type boolean ok))
                     (when flush
                       (c-flush c) (v:stb-vorbis-flush-pushdata f)
                       (is = -1 (v:stb-vorbis-get-sample-offset f))
                       (setf index 4000))
                     (loop :with window :of-type fixnum := 1
                           :while (< index (length data)) :do
                             (let* ((end (min (+ index window) (length data)))
                                    (n (c-push c (cffi:inc-pointer ptr index) (- end index) channels out samples))
                                    (frame (v:stb-vorbis-decode-frame-pushdata f data :start index :end end))
                                    (count (cffi:mem-ref samples :int)))
                               (declare (type fixnum end n count) (type v:frame frame))
                               (unless (and (= n (v:frame-bytes-consumed frame)) (= count (v:frame-count frame))
                                            (= (c-error c) (v:stb-vorbis-get-error f)))
                                 (setf ok nil) (loop-finish))
                               (unless (= (c-sample-offset c) (v:stb-vorbis-get-sample-offset f))
                                 (setf ok nil) (loop-finish))
                               (when (plusp count)
                                 (incf total count)
                                 (maxf delta (frame-delta frame (cffi:mem-ref out :pointer) 2 count)))
                               (cond ((plusp n) (incf index n) (setf window 29))
                                     ((= end (length data)) (loop-finish))
                                     (t (incf window 179)))))
                     (true ok (if flush "after flush" "ordinary fragmented input"))
                     (true (plusp total))
                     (is <= 3f-6 delta))))
            (v:stb-vorbis-close f) (c-close c)))))))

(define-test push-continued-packet
  :parent suite
  (let ((data (fixture "continued")))
    (declare (type (simple-array (unsigned-byte 8) (*)) data))
    (with-reference-input (ptr data)
      (cffi:with-foreign-objects ((used :int) (error :int) (output :pointer) (samples :int))
        (let* ((c (c-open-push ptr (length data) used error (cffi:null-pointer)))
               (f (v:stb-vorbis-open-pushdata data)) (at (v:decoder-consumed f)))
          (declare (type v:decoder f) (type fixnum at))
          (assert (not (cffi:null-pointer-p c)))
          (unwind-protect
               (progn
                 (is = (cffi:mem-ref used :int) at)
                 (loop :for window :of-type fixnum :in '(32 256) :do
                   ;; First leave the audio packet incomplete, then leave its
                   ;; successor without the continuation page header.
                   (let* ((end (min (length data) (+ at window)))
                          (n (c-push c (cffi:inc-pointer ptr at) (- end at)
                                     (cffi:null-pointer) output samples))
                          (frame (v:stb-vorbis-decode-frame-pushdata f data :start at :end end)))
                     (declare (type fixnum end n) (type v:frame frame))
                     (is = 0 n)
                     (is = n (v:frame-bytes-consumed frame))
                     (is = (cffi:mem-ref samples :int) (v:frame-count frame))
                     (is = (c-error c) (v:stb-vorbis-get-error f)))
                   (let* ((n (c-push c (cffi:inc-pointer ptr at) (- (length data) at)
                                     (cffi:null-pointer) output samples))
                          (frame (v:stb-vorbis-decode-frame-pushdata f data :start at))
                          (count (cffi:mem-ref samples :int)))
                     (declare (type fixnum n count) (type v:frame frame))
                     (true (plusp n))
                     (is = n (v:frame-bytes-consumed frame))
                     (is = count (v:frame-count frame))
                     (when (plusp count)
                       (is <= 3f-6 (frame-delta frame (cffi:mem-ref output :pointer) 6 count)))
                     (incf at n))))
            (v:stb-vorbis-close f) (c-close c)))))))

(define-test file-sections-and-open-errors
  :parent suite
  (let* ((mono (fixture "mono"))
         (data (concatenate '(simple-array (unsigned-byte 8) (*)) #(77 80 3 0) mono #(1 2 3 4))))
    (declare (type (simple-array (unsigned-byte 8) (*)) mono data))
    (is equalp (v:pcm-samples (v:stb-vorbis-decode-memory mono))
        (v:pcm-samples (v:stb-vorbis-decode-memory data :start 4 :end (+ 4 (length mono)))))
    (with-open-file (s (fixture-path "mono") :element-type '(unsigned-byte 8))
      (let ((f (v:stb-vorbis-open-file-section s (length mono) :close-on-close t)))
        (declare (type v:decoder f))
        (is = (v:stb-vorbis-stream-length-in-samples (v:stb-vorbis-open-memory mono)) (v:stb-vorbis-stream-length-in-samples f))
        (v:stb-vorbis-close f)
        (false (open-stream-p s))))
    (with-reference-input (ptr data)
      (cffi:with-foreign-object (error :int)
        (true (cffi:null-pointer-p (c-open ptr (length data) error (cffi:null-pointer))))
        (is = (cffi:mem-ref error :int)
            (handler-case (progn (v:stb-vorbis-open-memory data) 0) (v:vorbis-error (e) (v:vorbis-error-code e))))))))
