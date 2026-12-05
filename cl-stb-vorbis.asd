(in-package #:asdf-user)

(defclass stb-reference-library (asdf:source-file) ())

(defmethod asdf:source-file-type ((c stb-reference-library) (parent asdf:module))
  "c")

(defmethod asdf:output-files ((op asdf:compile-op) (c stb-reference-library))
  (let ((source (asdf:component-pathname c)))
    (list (make-pathname :type #+darwin "dylib" #+windows "dll" #-(or darwin windows) "so" :defaults source)
          (make-pathname :type "o" :defaults source))))

(defmethod asdf:perform ((op asdf:compile-op) (c stb-reference-library))
  (destructuring-bind (library object) (asdf:output-files op c)
    (ensure-directories-exist library)
    (uiop:symbol-call :cffi-toolchain :cc-compile object (asdf:input-files op c)
                      '("-std=gnu99" "-O3" "-ffp-contract=off"))
    (uiop:symbol-call :cffi-toolchain :link-shared-library library (list object "-lm"))))

(defmethod asdf:perform ((op asdf:load-op) (c stb-reference-library))
  (uiop:symbol-call :cffi :load-foreign-library
                    (first (asdf:output-files (asdf:make-operation 'asdf:compile-op) c))))

(asdf:defsystem "cl-stb-vorbis"
  :description "Common Lisp port of the stb_vorbis Ogg Vorbis decoder"
  :version "1.22.0"
  :depends-on ("alexandria")
  :components ((:file "package"))
  :in-order-to ((asdf:test-op (asdf:test-op "cl-stb-vorbis/test"))))

(asdf:defsystem "cl-stb-vorbis/test"
  :depends-on ("cl-stb-vorbis" "alexandria" "cffi" "cffi-toolchain" "cl-ppcre" "parachute")
  :pathname "test/"
  :components ((stb-reference-library "reference")
               (:file "tests" :depends-on ("reference"))
               (:static-file "mono.ogg")
               (:static-file "stereo.ogg")
               (:static-file "continued.ogg")
               (:static-file "surround.ogg"))
  :perform (asdf:test-op (op c)
             (unless (eq :passed (uiop:symbol-call :parachute :status
                                                  (uiop:symbol-call :parachute :test
                                                    (find-symbol "SUITE" :cl-stb-vorbis/test))))
               (error "cl-stb-vorbis differential tests failed"))))
