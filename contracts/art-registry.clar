;; Art Registry Smart Contract
;; Manages artwork registration, authentication, and provenance tracking
;; Provides immutable records for artwork authenticity and history

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u300))
(define-constant ERR-ARTWORK-NOT-FOUND (err u301))
(define-constant ERR-INVALID-INPUT (err u302))
(define-constant ERR-ALREADY-EXISTS (err u303))
(define-constant ERR-NOT-AUTHENTICATED (err u304))
(define-constant ERR-CONDITION-ERROR (err u305))

;; Authentication Status
(define-constant AUTH-PENDING u1)
(define-constant AUTH-VERIFIED u2)
(define-constant AUTH-REJECTED u3)

;; Condition Grades
(define-constant CONDITION-EXCELLENT u1)
(define-constant CONDITION-GOOD u2)
(define-constant CONDITION-FAIR u3)
(define-constant CONDITION-POOR u4)

;; Data Variables
(define-data-var next-artwork-id uint u1)
(define-data-var total-artworks uint u0)
(define-data-var total-authenticated uint u0)

;; Data Maps
(define-map artworks
    uint ;; artwork-id
    {
        title: (string-ascii 200),
        artist: (string-ascii 100),
        creation-year: uint,
        medium: (string-ascii 100),
        dimensions: (string-ascii 100),
        description: (string-ascii 500),
        owner: principal,
        registrar: principal,
        registration-date: uint,
        authentication-status: uint,
        current-condition: uint,
        estimated-value: uint,
        image-hash: (string-ascii 64),
        certificate-hash: (string-ascii 64)
    }
)

(define-map artwork-provenance
    uint ;; artwork-id
    (list 20 {
        event-type: (string-ascii 50),
        description: (string-ascii 200),
        date: uint,
        party: principal,
        location: (string-ascii 100)
    })
)

(define-map authentication-records
    uint ;; artwork-id
    (list 10 {
        authenticator: principal,
        date: uint,
        status: uint,
        report: (string-ascii 300),
        certificate-hash: (string-ascii 64)
    })
)

(define-map condition-reports
    uint ;; artwork-id
    (list 15 {
        inspector: principal,
        date: uint,
        condition: uint,
        report: (string-ascii 400),
        treatment: (optional (string-ascii 200))
    })
)

(define-map artist-registry
    principal ;; artist-address
    {
        name: (string-ascii 100),
        biography: (string-ascii 500),
        verification-status: bool,
        total-works: uint
    }
)

(define-map owner-collections
    principal ;; owner-address
    (list 100 uint) ;; list of artwork IDs
)

;; Public Functions

;; Register a new artwork
(define-public (register-artwork
    (title (string-ascii 200))
    (artist (string-ascii 100))
    (creation-year uint)
    (medium (string-ascii 100))
    (dimensions (string-ascii 100))
    (description (string-ascii 500))
    (estimated-value uint)
    (image-hash (string-ascii 64))
)
    (let (
        (artwork-id (var-get next-artwork-id))
        (current-collection (default-to (list) (map-get? owner-collections tx-sender)))
    )
        (asserts! (> (len title) u0) ERR-INVALID-INPUT)
        (asserts! (> (len artist) u0) ERR-INVALID-INPUT)
        (asserts! (> creation-year u0) ERR-INVALID-INPUT)
        (asserts! (> (len image-hash) u0) ERR-INVALID-INPUT)
        
        ;; Create artwork record
        (map-set artworks artwork-id
            {
                title: title,
                artist: artist,
                creation-year: creation-year,
                medium: medium,
                dimensions: dimensions,
                description: description,
                owner: tx-sender,
                registrar: tx-sender,
                registration-date: burn-block-height,
                authentication-status: AUTH-PENDING,
                current-condition: CONDITION-GOOD,
                estimated-value: estimated-value,
                image-hash: image-hash,
                certificate-hash: ""
            }
        )
        
        ;; Initialize provenance with registration event
        (map-set artwork-provenance artwork-id
            (list {
                event-type: "Registration",
                description: "Initial artwork registration",
                date: burn-block-height,
                party: tx-sender,
                location: "Digital Registry"
            })
        )
        
        ;; Update owner collection
        (map-set owner-collections tx-sender
            (unwrap! (as-max-len? (append current-collection artwork-id) u100) ERR-INVALID-INPUT)
        )
        
        ;; Update counters
        (var-set next-artwork-id (+ artwork-id u1))
        (var-set total-artworks (+ (var-get total-artworks) u1))
        
        (ok artwork-id)
    )
)

;; Authenticate artwork by authorized expert
(define-public (authenticate-artwork
    (artwork-id uint)
    (status uint)
    (report (string-ascii 300))
    (certificate-hash (string-ascii 64))
)
    (let (
        (artwork (unwrap! (map-get? artworks artwork-id) ERR-ARTWORK-NOT-FOUND))
        (current-auths (default-to (list) (map-get? authentication-records artwork-id)))
        (new-auth {
            authenticator: tx-sender,
            date: burn-block-height,
            status: status,
            report: report,
            certificate-hash: certificate-hash
        })
    )
        (asserts! (<= status u3) ERR-INVALID-INPUT)
        (asserts! (> (len report) u0) ERR-INVALID-INPUT)
        
        ;; Update artwork authentication status
        (map-set artworks artwork-id
            (merge artwork {
                authentication-status: status,
                certificate-hash: certificate-hash
            })
        )
        
        ;; Add authentication record
        (map-set authentication-records artwork-id
            (unwrap! (as-max-len? (append current-auths new-auth) u10) ERR-INVALID-INPUT)
        )
        
        ;; Update authenticated count if verified
        (if (is-eq status AUTH-VERIFIED)
            (var-set total-authenticated (+ (var-get total-authenticated) u1))
            true
        )
        
        (ok true)
    )
)

;; Update artwork condition
(define-public (update-condition
    (artwork-id uint)
    (condition uint)
    (report (string-ascii 400))
    (treatment (optional (string-ascii 200)))
)
    (let (
        (artwork (unwrap! (map-get? artworks artwork-id) ERR-ARTWORK-NOT-FOUND))
        (current-reports (default-to (list) (map-get? condition-reports artwork-id)))
        (new-report {
            inspector: tx-sender,
            date: burn-block-height,
            condition: condition,
            report: report,
            treatment: treatment
        })
    )
        (asserts! (<= condition u4) ERR-INVALID-INPUT)
        (asserts! (> (len report) u0) ERR-INVALID-INPUT)
        
        ;; Update artwork condition
        (map-set artworks artwork-id
            (merge artwork {current-condition: condition})
        )
        
        ;; Add condition report
        (map-set condition-reports artwork-id
            (unwrap! (as-max-len? (append current-reports new-report) u15) ERR-INVALID-INPUT)
        )
        
        (ok true)
    )
)

;; Add provenance event
(define-public (add-provenance-event
    (artwork-id uint)
    (event-type (string-ascii 50))
    (description (string-ascii 200))
    (location (string-ascii 100))
)
    (let (
        (artwork (unwrap! (map-get? artworks artwork-id) ERR-ARTWORK-NOT-FOUND))
        (current-provenance (default-to (list) (map-get? artwork-provenance artwork-id)))
        (new-event {
            event-type: event-type,
            description: description,
            date: burn-block-height,
            party: tx-sender,
            location: location
        })
    )
        (asserts! (is-eq tx-sender (get owner artwork)) ERR-NOT-AUTHORIZED)
        (asserts! (> (len event-type) u0) ERR-INVALID-INPUT)
        
        ;; Add provenance event
        (map-set artwork-provenance artwork-id
            (unwrap! (as-max-len? (append current-provenance new-event) u20) ERR-INVALID-INPUT)
        )
        
        (ok true)
    )
)

;; Register artist profile
(define-public (register-artist
    (name (string-ascii 100))
    (biography (string-ascii 500))
)
    (begin
        (asserts! (> (len name) u0) ERR-INVALID-INPUT)
        (asserts! (is-none (map-get? artist-registry tx-sender)) ERR-ALREADY-EXISTS)
        
        (map-set artist-registry tx-sender
            {
                name: name,
                biography: biography,
                verification-status: false,
                total-works: u0
            }
        )
        
        (ok true)
    )
)

;; Verify artist (admin function)
(define-public (verify-artist (artist-address principal))
    (let (
        (artist (unwrap! (map-get? artist-registry artist-address) ERR-ARTWORK-NOT-FOUND))
    )
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        
        (map-set artist-registry artist-address
            (merge artist {verification-status: true})
        )
        
        (ok true)
    )
)

;; Read-Only Functions

;; Get artwork details
(define-read-only (get-artwork (artwork-id uint))
    (map-get? artworks artwork-id)
)

;; Get artwork provenance
(define-read-only (get-provenance (artwork-id uint))
    (map-get? artwork-provenance artwork-id)
)

;; Get authentication records
(define-read-only (get-authentication-records (artwork-id uint))
    (map-get? authentication-records artwork-id)
)

;; Get condition reports
(define-read-only (get-condition-reports (artwork-id uint))
    (map-get? condition-reports artwork-id)
)

;; Get artist profile
(define-read-only (get-artist (artist-address principal))
    (map-get? artist-registry artist-address)
)

;; Get owner collection
(define-read-only (get-owner-collection (owner-address principal))
    (map-get? owner-collections owner-address)
)

;; Verify artwork authenticity
(define-read-only (is-authenticated (artwork-id uint))
    (match (map-get? artworks artwork-id)
        artwork (is-eq (get authentication-status artwork) AUTH-VERIFIED)
        false
    )
)

;; Get system statistics
(define-read-only (get-system-stats)
    {
        total-artworks: (var-get total-artworks),
        total-authenticated: (var-get total-authenticated),
        next-id: (var-get next-artwork-id)
    }
)

