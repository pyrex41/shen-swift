(target "sys.shen")

(insert-after bifrost-check-hash hash)
(define bifrost-check-hash
  -> (= (hash [a 1] 97) (hash [a 1.0] 97)))

(insert-after bifrost-check-hashkey hashkey)
(define bifrost-check-hashkey
  -> (= (hash key 1) 1))

(insert-after (call if) bifrost-check-hashkey)
(if (and (bifrost-check-hash) (bifrost-check-hashkey))
    (output "BIFROST-PASS shen-swift ~A~%" (version))
    (simple-error "shen-swift kernel contract failed"))
