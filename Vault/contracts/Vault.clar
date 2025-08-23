;; Nexarix Confidentiality Vault
;; Advanced encrypted data custody and permission orchestration system

;; System fault identifiers
(define-constant FAULT-FORBIDDEN-ENTRY (err u1))
(define-constant FAULT-ENTITY-DUPLICATE (err u2))
(define-constant FAULT-ENTITY-ABSENT (err u3))
(define-constant FAULT-CLEARANCE-INVALID (err u4))
(define-constant FAULT-CUSTODY-EXPIRED (err u5))
(define-constant FAULT-PARAMETER-MALFORMED (err u6))

;; Core data repositories
(define-map entity-registry
    principal
    {
        operational-status: bool,
        cryptographic-fingerprint: (optional (buff 32)),
        chronicle-timestamp: uint,
        clearance-tier: uint,
    }
)

(define-map custody-authorization-ledger
    {
        vault-keeper: principal,
        information-seeker: principal,
    }
    {
        authorization-active: bool,
        custody-termination-block: uint,
        delegated-clearance-tier: uint,
    }
)

(define-map confidentiality-taxonomy
    uint
    {
        classification-label: (string-ascii 64),
        baseline-clearance-requirement: uint,
    }
)

;; Internal validation procedures
(define-private (is-vault-overseer (invoking-entity principal))
    (is-eq invoking-entity (var-get vault-overseer-principal))
)

(define-private (validate-custody-authorization
        (vault-keeper principal)
        (information-seeker principal)
    )
    (let ((custody-metadata (default-to {
            authorization-active: false,
            custody-termination-block: u0,
            delegated-clearance-tier: u0,
        }
            (map-get? custody-authorization-ledger {
                vault-keeper: vault-keeper,
                information-seeker: information-seeker,
            })
        )))
        (and
            (get authorization-active custody-metadata)
            (> (get custody-termination-block custody-metadata) block-height)
        )
    )
)

(define-private (validate-cryptographic-buffer (buffer-input (optional (buff 32))))
    (match buffer-input
        buffer-data (is-eq (len buffer-data) u32)
        false
    )
)

(define-private (is-registered-entity (entity principal))
    (is-some (map-get? entity-registry entity))
)

;; System configuration variables
(define-data-var vault-overseer-principal principal tx-sender)
(define-data-var baseline-clearance-tier uint u1)
(define-data-var maximum-clearance-tier uint u5)

;; Public interface functions
(define-public (establish-entity-presence (initial-cryptographic-fingerprint (optional (buff 32))))
    (let ((invoking-entity tx-sender))
        (asserts! (is-none (map-get? entity-registry invoking-entity))
            FAULT-ENTITY-DUPLICATE
        )
        (asserts!
            (validate-cryptographic-buffer initial-cryptographic-fingerprint)
            FAULT-PARAMETER-MALFORMED
        )
        (ok (map-set entity-registry invoking-entity {
            operational-status: true,
            cryptographic-fingerprint: initial-cryptographic-fingerprint,
            chronicle-timestamp: block-height,
            clearance-tier: (var-get baseline-clearance-tier),
        }))
    )
)

(define-public (refresh-cryptographic-fingerprint (updated-fingerprint (buff 32)))
    (let (
            (invoking-entity tx-sender)
            (current-entity-metadata (unwrap! (map-get? entity-registry invoking-entity)
                FAULT-ENTITY-ABSENT
            ))
        )
        (asserts! (is-eq (len updated-fingerprint) u32) FAULT-PARAMETER-MALFORMED)
        (ok (map-set entity-registry invoking-entity
            (merge current-entity-metadata {
                cryptographic-fingerprint: (some updated-fingerprint),
                chronicle-timestamp: block-height,
            })
        ))
    )
)

(define-public (delegate-information-custody
        (seeker-entity principal)
        (custody-clearance-tier uint)
        (custody-duration-blocks uint)
    )
    (let (
            (vault-keeper-entity tx-sender)
            (keeper-metadata (unwrap! (map-get? entity-registry vault-keeper-entity)
                FAULT-ENTITY-ABSENT
            ))
            (custody-expiration-block (+ block-height custody-duration-blocks))
        )
        (asserts! (is-registered-entity seeker-entity) FAULT-PARAMETER-MALFORMED)
        (asserts!
            (<= custody-clearance-tier (get clearance-tier keeper-metadata))
            FAULT-CLEARANCE-INVALID
        )
        (asserts! (< block-height custody-expiration-block)
            FAULT-PARAMETER-MALFORMED
        )
        (ok (map-set custody-authorization-ledger {
            vault-keeper: vault-keeper-entity,
            information-seeker: seeker-entity,
        } {
            authorization-active: true,
            custody-termination-block: custody-expiration-block,
            delegated-clearance-tier: custody-clearance-tier,
        }))
    )
)

(define-public (terminate-information-custody (seeker-entity principal))
    (let ((vault-keeper-entity tx-sender))
        (asserts! (is-registered-entity seeker-entity) FAULT-PARAMETER-MALFORMED)
        (ok (map-delete custody-authorization-ledger {
            vault-keeper: vault-keeper-entity,
            information-seeker: seeker-entity,
        }))
    )
)

(define-public (retrieve-custodial-information (target-vault-keeper principal))
    (let (
            (information-seeker tx-sender)
            (custody-permissions (unwrap!
                (map-get? custody-authorization-ledger {
                    vault-keeper: target-vault-keeper,
                    information-seeker: information-seeker,
                })
                FAULT-FORBIDDEN-ENTRY
            ))
        )
        (asserts!
            (validate-custody-authorization target-vault-keeper
                information-seeker
            )
            FAULT-CUSTODY-EXPIRED
        )
        (ok (map-get? entity-registry target-vault-keeper))
    )
)

(define-public (elevate-entity-clearance
        (target-entity principal)
        (new-clearance-tier uint)
    )
    (let ((overseer-entity tx-sender))
        (asserts! (is-vault-overseer overseer-entity) FAULT-FORBIDDEN-ENTRY)
        (asserts! (is-registered-entity target-entity) FAULT-PARAMETER-MALFORMED)
        (asserts!
            (and
                (>= new-clearance-tier (var-get baseline-clearance-tier))
                (<= new-clearance-tier (var-get maximum-clearance-tier))
            )
            FAULT-CLEARANCE-INVALID
        )
        (match (map-get? entity-registry target-entity)
            current-entity-metadata (ok (map-set entity-registry target-entity
                (merge current-entity-metadata {
                    clearance-tier: new-clearance-tier,
                    chronicle-timestamp: block-height,
                })
            ))
            FAULT-ENTITY-ABSENT
        )
    )
)

;; Information retrieval functions
(define-read-only (fetch-entity-metadata (target-entity principal))
    (map-get? entity-registry target-entity)
)

(define-read-only (verify-custody-authorization
        (vault-keeper principal)
        (information-seeker principal)
    )
    (some (validate-custody-authorization vault-keeper information-seeker))
)

(define-read-only (fetch-custody-permissions
        (vault-keeper principal)
        (information-seeker principal)
    )
    (map-get? custody-authorization-ledger {
        vault-keeper: vault-keeper,
        information-seeker: information-seeker,
    })
)

;; System initialization sequence
(begin
    (map-set confidentiality-taxonomy u1 {
        classification-label: "Public-Visibility",
        baseline-clearance-requirement: u1,
    })
    (map-set confidentiality-taxonomy u2 {
        classification-label: "Restricted-Access",
        baseline-clearance-requirement: u2,
    })
    (map-set confidentiality-taxonomy u3 {
        classification-label: "Classified-Intelligence",
        baseline-clearance-requirement: u3,
    })
    (map-set confidentiality-taxonomy u4 {
        classification-label: "Strategic-Assets",
        baseline-clearance-requirement: u4,
    })
    (map-set confidentiality-taxonomy u5 {
        classification-label: "Critical-Vault",
        baseline-clearance-requirement: u5,
    })
)
