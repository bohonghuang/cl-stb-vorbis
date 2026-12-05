(in-package #:asdf-user)

(defclass stb-reference-library (asdf:source-file)
  ((bridge :initarg :bridge :reader stb-reference-bridge)))

(defmethod asdf:source-file-type ((c stb-reference-library) (parent asdf:module))
  "c")

(defmethod asdf:input-files ((op asdf:compile-op) (c stb-reference-library))
  (append (call-next-method)
          (list (merge-pathnames (stb-reference-bridge c) (asdf:component-pathname c)))))

(defmethod asdf:output-files ((op asdf:compile-op) (c stb-reference-library))
  (destructuring-bind (source bridge) (asdf:input-files op c)
    (list (make-pathname :type #+darwin "dylib" #+windows "dll" #-(or darwin windows) "so" :defaults source)
          (make-pathname :type "o" :defaults source)
          (make-pathname :type "o" :defaults bridge))))

(defmethod asdf:perform ((op asdf:compile-op) (c stb-reference-library))
  (destructuring-bind (library source-object bridge-object) (asdf:output-files op c)
    (destructuring-bind (source bridge) (asdf:input-files op c)
      (let ((flags '("-std=gnu99" "-O3" "-ffp-contract=off")))
        (ensure-directories-exist library)
        (uiop:symbol-call :cffi-toolchain :cc-compile source-object (list source) flags)
        (uiop:symbol-call :cffi-toolchain :cc-compile bridge-object (list bridge) flags)
        (uiop:symbol-call :cffi-toolchain :link-shared-library library
                          (list source-object bridge-object "-lm"))))))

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
  :depends-on ("cl-stb-vorbis" "cffi" "cffi-toolchain" "parachute")
  :pathname "test/"
  :components ((stb-reference-library "stb_vorbis" :bridge "reference.c")
               (:file "tests" :depends-on ("stb_vorbis"))
               (:static-file "reference.c")
               (:static-file "mono.ogg")
               (:static-file "stereo.ogg")
               (:static-file "continued.ogg")
               (:static-file "surround.ogg"))
  :perform (asdf:test-op (op c)
             (unless (eq :passed (uiop:symbol-call :parachute :status
                                                  (uiop:symbol-call :parachute :test
                                                    (find-symbol "SUITE" :cl-stb-vorbis/test))))
               (error "cl-stb-vorbis differential tests failed"))))
