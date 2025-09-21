;; Ownership Transfer Smart Contract
;; Handles secure transfer of artwork ownership with escrow and verification
;; Maintains complete ownership history and transfer records

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u400))
(define-constant ERR-ARTWORK-NOT-FOUND (err u401))
(define-constant ERR-TRANSFER-NOT-FOUND (err u402))
(define-constant ERR-INVALID-AMOUNT (err u403))
(define-constant ERR-TRANSFER-COMPLETED (err u404))
(define-constant ERR-INSUFFICIENT-FUNDS (err u405))
(define-constant ERR-TRANSFER-CANCELLED (err u406))

;; Transfer Status
(define-constant STATUS-PENDING u1)
(define-constant STATUS-ACCEPTED u2)
(define-constant STATUS-COMPLETED u3)
(define-constant STATUS-CANCELLED u4)

;; Data Variables
(define-data-var next-transfer-id uint u1)
(define-data-var total-transfers uint u0)
(define-data-var total-completed uint u0)

;; Data Maps
(define-map transfer-proposals
    uint ;; transfer-id
    {
        artwork-id: uint,
        current-owner: principal,
        proposed-buyer: principal,
        sale-price: uint,
        escrow-amount: uint,
        proposal-date: uint,
        expiration-date: uint,
        status: uint,
        terms: (string-ascii 300),
        auction-house: (optional principal)
    }
)

(define-map ownership-history
    uint ;; artwork-id
    (list 50 {
        previous-owner: principal,
        new-owner: principal,
        transfer-date: uint,
        sale-price: uint,
        transfer-method: (string-ascii 50),
        documentation: (string-ascii 200)
    })
)

(define-map escrow-deposits
    uint ;; transfer-id
    {
        buyer: principal,
        amount: uint,
        deposit-date: uint,
        released: bool
    }
)

(define-map artwork-ownership
    uint ;; artwork-id
    {
        current-owner: principal,
        acquisition-date: uint,
        acquisition-price: uint,
        verified: bool
    }
)

(define-map pending-transfers-by-buyer
    principal ;; buyer address
    (list 20 uint) ;; list of transfer IDs
)

(define-map pending-transfers-by-seller
    principal ;; seller address
    (list 20 uint) ;; list of transfer IDs
)

;; Public Functions

;; Initiate ownership transfer
(define-public (initiate-transfer
    (artwork-id uint)
    (proposed-buyer principal)
    (sale-price uint)
    (terms (string-ascii 300))
    (duration-blocks uint)
)
    (let (
        (transfer-id (var-get next-transfer-id))
        (expiration (+ burn-block-height duration-blocks))
        (buyer-pending (default-to (list) (map-get? pending-transfers-by-buyer proposed-buyer)))
        (seller-pending (default-to (list) (map-get? pending-transfers-by-seller tx-sender)))
    )
        (asserts! (> sale-price u0) ERR-INVALID-AMOUNT)
        (asserts! (> duration-blocks u0) ERR-INVALID-AMOUNT)
        (asserts! (not (is-eq tx-sender proposed-buyer)) ERR-NOT-AUTHORIZED)
        
        ;; Create transfer proposal
        (map-set transfer-proposals transfer-id
            {
                artwork-id: artwork-id,
                current-owner: tx-sender,
                proposed-buyer: proposed-buyer,
                sale-price: sale-price,
                escrow-amount: u0,
                proposal-date: burn-block-height,
                expiration-date: expiration,
                status: STATUS-PENDING,
                terms: terms,
                auction-house: none
            }
        )
        
        ;; Update pending transfers
        (map-set pending-transfers-by-buyer proposed-buyer
            (unwrap! (as-max-len? (append buyer-pending transfer-id) u20) ERR-INVALID-AMOUNT)
        )
        
        (map-set pending-transfers-by-seller tx-sender
            (unwrap! (as-max-len? (append seller-pending transfer-id) u20) ERR-INVALID-AMOUNT)
        )
        
        ;; Update counters
        (var-set next-transfer-id (+ transfer-id u1))
        (var-set total-transfers (+ (var-get total-transfers) u1))
        
        (ok transfer-id)
    )
)

;; Accept transfer and deposit escrow
(define-public (accept-transfer (transfer-id uint))
    (let (
        (transfer (unwrap! (map-get? transfer-proposals transfer-id) ERR-TRANSFER-NOT-FOUND))
        (escrow-amount (/ (get sale-price transfer) u10)) ;; 10% escrow
    )
        (asserts! (is-eq tx-sender (get proposed-buyer transfer)) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status transfer) STATUS-PENDING) ERR-TRANSFER-COMPLETED)
        (asserts! (<= burn-block-height (get expiration-date transfer)) ERR-TRANSFER-CANCELLED)
        (asserts! (>= (stx-get-balance tx-sender) escrow-amount) ERR-INSUFFICIENT-FUNDS)
        
        ;; Transfer escrow to contract
        (try! (stx-transfer? escrow-amount tx-sender (as-contract tx-sender)))
        
        ;; Update transfer status
        (map-set transfer-proposals transfer-id
            (merge transfer {
                status: STATUS-ACCEPTED,
                escrow-amount: escrow-amount
            })
        )
        
        ;; Record escrow deposit
        (map-set escrow-deposits transfer-id
            {
                buyer: tx-sender,
                amount: escrow-amount,
                deposit-date: burn-block-height,
                released: false
            }
        )
        
        (ok true)
    )
)

;; Complete transfer with full payment
(define-public (complete-transfer (transfer-id uint))
    (let (
        (transfer (unwrap! (map-get? transfer-proposals transfer-id) ERR-TRANSFER-NOT-FOUND))
        (escrow (unwrap! (map-get? escrow-deposits transfer-id) ERR-TRANSFER-NOT-FOUND))
        (remaining-payment (- (get sale-price transfer) (get escrow-amount transfer)))
        (artwork-id (get artwork-id transfer))
        (current-history (default-to (list) (map-get? ownership-history artwork-id)))
    )
        (asserts! (is-eq tx-sender (get proposed-buyer transfer)) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status transfer) STATUS-ACCEPTED) ERR-TRANSFER-COMPLETED)
        (asserts! (>= (stx-get-balance tx-sender) remaining-payment) ERR-INSUFFICIENT-FUNDS)
        
        ;; Transfer remaining payment to seller
        (try! (stx-transfer? remaining-payment tx-sender (get current-owner transfer)))
        
        ;; Release escrow to seller
        (try! (as-contract (stx-transfer? (get escrow-amount transfer) tx-sender (get current-owner transfer))))
        
        ;; Update transfer status
        (map-set transfer-proposals transfer-id
            (merge transfer {status: STATUS-COMPLETED})
        )
        
        ;; Update escrow status
        (map-set escrow-deposits transfer-id
            (merge escrow {released: true})
        )
        
        ;; Update artwork ownership
        (map-set artwork-ownership artwork-id
            {
                current-owner: (get proposed-buyer transfer),
                acquisition-date: burn-block-height,
                acquisition-price: (get sale-price transfer),
                verified: true
            }
        )
        
        ;; Add to ownership history
        (let (
            (history-entry {
                previous-owner: (get current-owner transfer),
                new-owner: (get proposed-buyer transfer),
                transfer-date: burn-block-height,
                sale-price: (get sale-price transfer),
                transfer-method: "Direct Sale",
                documentation: "Blockchain verified transfer"
            })
        )
            (map-set ownership-history artwork-id
                (unwrap! (as-max-len? (append current-history history-entry) u50) ERR-INVALID-AMOUNT)
            )
        )
        
        ;; Update completed transfers counter
        (var-set total-completed (+ (var-get total-completed) u1))
        
        (ok true)
    )
)

;; Cancel transfer proposal
(define-public (cancel-transfer (transfer-id uint))
    (let (
        (transfer (unwrap! (map-get? transfer-proposals transfer-id) ERR-TRANSFER-NOT-FOUND))
        (escrow (map-get? escrow-deposits transfer-id))
    )
        (asserts! (or 
            (is-eq tx-sender (get current-owner transfer))
            (is-eq tx-sender (get proposed-buyer transfer))
        ) ERR-NOT-AUTHORIZED)
        (asserts! (not (is-eq (get status transfer) STATUS-COMPLETED)) ERR-TRANSFER-COMPLETED)
        
        ;; Refund escrow if deposited
        (match escrow
            deposit (if (not (get released deposit))
                (try! (as-contract (stx-transfer? (get amount deposit) tx-sender (get buyer deposit))))
                true
            )
            true
        )
        
        ;; Update transfer status
        (map-set transfer-proposals transfer-id
            (merge transfer {status: STATUS-CANCELLED})
        )
        
        (ok true)
    )
)

;; Register initial artwork ownership
(define-public (register-initial-ownership
    (artwork-id uint)
    (initial-owner principal)
    (acquisition-price uint)
)
    (begin
        (asserts! (is-none (map-get? artwork-ownership artwork-id)) ERR-TRANSFER-COMPLETED)
        
        (map-set artwork-ownership artwork-id
            {
                current-owner: initial-owner,
                acquisition-date: burn-block-height,
                acquisition-price: acquisition-price,
                verified: true
            }
        )
        
        ;; Initialize ownership history
        (map-set ownership-history artwork-id
            (list {
                previous-owner: initial-owner,
                new-owner: initial-owner,
                transfer-date: burn-block-height,
                sale-price: acquisition-price,
                transfer-method: "Initial Registration",
                documentation: "First ownership record"
            })
        )
        
        (ok true)
    )
)

;; Read-Only Functions

;; Get transfer proposal details
(define-read-only (get-transfer (transfer-id uint))
    (map-get? transfer-proposals transfer-id)
)

;; Get artwork ownership information
(define-read-only (get-current-owner (artwork-id uint))
    (map-get? artwork-ownership artwork-id)
)

;; Get complete ownership history
(define-read-only (get-ownership-history (artwork-id uint))
    (map-get? ownership-history artwork-id)
)

;; Get escrow deposit information
(define-read-only (get-escrow-deposit (transfer-id uint))
    (map-get? escrow-deposits transfer-id)
)

;; Get pending transfers for buyer
(define-read-only (get-pending-purchases (buyer principal))
    (map-get? pending-transfers-by-buyer buyer)
)

;; Get pending transfers for seller
(define-read-only (get-pending-sales (seller principal))
    (map-get? pending-transfers-by-seller seller)
)

;; Verify current ownership
(define-read-only (verify-current-owner (artwork-id uint) (claimed-owner principal))
    (match (map-get? artwork-ownership artwork-id)
        ownership (is-eq (get current-owner ownership) claimed-owner)
        false
    )
)

;; Get transfer statistics
(define-read-only (get-transfer-stats)
    {
        total-transfers: (var-get total-transfers),
        completed-transfers: (var-get total-completed),
        next-id: (var-get next-transfer-id)
    }
)

;; Check if transfer is active
(define-read-only (is-transfer-active (transfer-id uint))
    (match (map-get? transfer-proposals transfer-id)
        transfer (and
            (not (is-eq (get status transfer) STATUS-COMPLETED))
            (not (is-eq (get status transfer) STATUS-CANCELLED))
            (> (get expiration-date transfer) burn-block-height)
        )
        false
    )
)

