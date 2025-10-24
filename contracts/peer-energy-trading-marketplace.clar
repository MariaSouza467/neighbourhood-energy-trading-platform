;; Peer Energy Trading Marketplace
;; Facilitates automated energy trading between neighbours based on real-time production and consumption

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-invalid-input (err u203))
(define-constant err-unauthorized (err u204))
(define-constant err-insufficient-balance (err u205))
(define-constant err-order-filled (err u206))
(define-constant err-order-expired (err u207))

;; Data Variables
(define-data-var order-id-nonce uint u0)
(define-data-var trade-id-nonce uint u0)
(define-data-var total-volume-traded uint u0)
(define-data-var market-price uint u100)
(define-data-var rec-id-nonce uint u0)

;; Data Maps
(define-map energy-orders
  { order-id: uint }
  {
    trader: principal,
    order-type: (string-ascii 10),
    energy-amount: uint,
    price-per-unit: uint,
    total-value: uint,
    filled-amount: uint,
    status: (string-ascii 20),
    expiry-block: uint,
    created-at: uint
  }
)

(define-map completed-trades
  { trade-id: uint }
  {
    buyer: principal,
    seller: principal,
    energy-amount: uint,
    price-per-unit: uint,
    total-cost: uint,
    settlement-status: (string-ascii 20),
    timestamp: uint
  }
)

(define-map trader-balances
  { trader: principal }
  {
    energy-balance: uint,
    payment-balance: uint,
    total-bought: uint,
    total-sold: uint,
    reputation-score: uint
  }
)

(define-map renewable-energy-certificates
  { rec-id: uint }
  {
    owner: principal,
    energy-source: (string-ascii 20),
    energy-amount: uint,
    issue-date: uint,
    verification-status: bool,
    transferred: bool
  }
)

(define-map grid-service-rewards
  { participant: principal, period: uint }
  {
    contribution-amount: uint,
    reward-points: uint,
    reward-amount: uint,
    claimed: bool
  }
)

(define-map price-history
  { timestamp: uint }
  {
    opening-price: uint,
    closing-price: uint,
    high-price: uint,
    low-price: uint,
    volume: uint
  }
)

(define-map order-book
  { price-level: uint, order-type: (string-ascii 10) }
  {
    total-volume: uint,
    order-count: uint
  }
)

;; Private Functions
(define-private (is-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (calculate-total-cost (amount uint) (price uint))
  (* amount price)
)

(define-private (calculate-reputation-score (bought uint) (sold uint))
  (let
    (
      (total-activity (+ bought sold))
    )
    (if (is-eq total-activity u0)
      u50
      (/ (* (+ bought sold) u100) (+ total-activity u1))
    )
  )
)

;; Public Functions

;; Initialize trader balance
(define-public (register-trader (initial-energy uint) (initial-payment uint))
  (let
    (
      (existing-balance (map-get? trader-balances { trader: tx-sender }))
    )
    (asserts! (is-none existing-balance) err-already-exists)
    (map-set trader-balances
      { trader: tx-sender }
      {
        energy-balance: initial-energy,
        payment-balance: initial-payment,
        total-bought: u0,
        total-sold: u0,
        reputation-score: u50
      }
    )
    (ok true)
  )
)

;; Create sell order
(define-public (create-sell-order (energy-amount uint) (price-per-unit uint) (expiry-blocks uint))
  (let
    (
      (new-order-id (+ (var-get order-id-nonce) u1))
      (balance (unwrap! (map-get? trader-balances { trader: tx-sender }) err-not-found))
      (total-cost (calculate-total-cost energy-amount price-per-unit))
    )
    (asserts! (> energy-amount u0) err-invalid-input)
    (asserts! (> price-per-unit u0) err-invalid-input)
    (asserts! (>= (get energy-balance balance) energy-amount) err-insufficient-balance)
    (map-set energy-orders
      { order-id: new-order-id }
      {
        trader: tx-sender,
        order-type: "sell",
        energy-amount: energy-amount,
        price-per-unit: price-per-unit,
        total-value: total-cost,
        filled-amount: u0,
        status: "open",
        expiry-block: (+ stacks-block-height expiry-blocks),
        created-at: stacks-block-height
      }
    )
    (map-set trader-balances
      { trader: tx-sender }
      (merge balance { energy-balance: (- (get energy-balance balance) energy-amount) })
    )
    (var-set order-id-nonce new-order-id)
    (ok new-order-id)
  )
)

;; Create buy order
(define-public (create-buy-order (energy-amount uint) (price-per-unit uint) (expiry-blocks uint))
  (let
    (
      (new-order-id (+ (var-get order-id-nonce) u1))
      (balance (unwrap! (map-get? trader-balances { trader: tx-sender }) err-not-found))
      (total-cost (calculate-total-cost energy-amount price-per-unit))
    )
    (asserts! (> energy-amount u0) err-invalid-input)
    (asserts! (> price-per-unit u0) err-invalid-input)
    (asserts! (>= (get payment-balance balance) total-cost) err-insufficient-balance)
    (map-set energy-orders
      { order-id: new-order-id }
      {
        trader: tx-sender,
        order-type: "buy",
        energy-amount: energy-amount,
        price-per-unit: price-per-unit,
        total-value: total-cost,
        filled-amount: u0,
        status: "open",
        expiry-block: (+ stacks-block-height expiry-blocks),
        created-at: stacks-block-height
      }
    )
    (map-set trader-balances
      { trader: tx-sender }
      (merge balance { payment-balance: (- (get payment-balance balance) total-cost) })
    )
    (var-set order-id-nonce new-order-id)
    (ok new-order-id)
  )
)

;; Execute trade between matching orders
(define-public (execute-trade (buy-order-id uint) (sell-order-id uint) (trade-amount uint))
  (let
    (
      (buy-order (unwrap! (map-get? energy-orders { order-id: buy-order-id }) err-not-found))
      (sell-order (unwrap! (map-get? energy-orders { order-id: sell-order-id }) err-not-found))
      (buyer-balance (unwrap! (map-get? trader-balances { trader: (get trader buy-order) }) err-not-found))
      (seller-balance (unwrap! (map-get? trader-balances { trader: (get trader sell-order) }) err-not-found))
      (trade-cost (calculate-total-cost trade-amount (get price-per-unit buy-order)))
      (new-trade-id (+ (var-get trade-id-nonce) u1))
    )
    (asserts! (is-eq (get order-type buy-order) "buy") err-invalid-input)
    (asserts! (is-eq (get order-type sell-order) "sell") err-invalid-input)
    (asserts! (is-eq (get status buy-order) "open") err-order-filled)
    (asserts! (is-eq (get status sell-order) "open") err-order-filled)
    (asserts! (< stacks-block-height (get expiry-block buy-order)) err-order-expired)
    (asserts! (< stacks-block-height (get expiry-block sell-order)) err-order-expired)
    (asserts! (<= trade-amount (- (get energy-amount sell-order) (get filled-amount sell-order))) err-invalid-input)
    (asserts! (<= trade-amount (- (get energy-amount buy-order) (get filled-amount buy-order))) err-invalid-input)
    
    ;; Update buyer balance
    (map-set trader-balances
      { trader: (get trader buy-order) }
      (merge buyer-balance {
        energy-balance: (+ (get energy-balance buyer-balance) trade-amount),
        total-bought: (+ (get total-bought buyer-balance) trade-amount)
      })
    )
    
    ;; Update seller balance
    (map-set trader-balances
      { trader: (get trader sell-order) }
      (merge seller-balance {
        payment-balance: (+ (get payment-balance seller-balance) trade-cost),
        total-sold: (+ (get total-sold seller-balance) trade-amount)
      })
    )
    
    ;; Record completed trade
    (map-set completed-trades
      { trade-id: new-trade-id }
      {
        buyer: (get trader buy-order),
        seller: (get trader sell-order),
        energy-amount: trade-amount,
        price-per-unit: (get price-per-unit buy-order),
        total-cost: trade-cost,
        settlement-status: "completed",
        timestamp: stacks-block-height
      }
    )
    
    ;; Update orders
    (map-set energy-orders
      { order-id: buy-order-id }
      (merge buy-order {
        filled-amount: (+ (get filled-amount buy-order) trade-amount),
        status: (if (is-eq (+ (get filled-amount buy-order) trade-amount) (get energy-amount buy-order)) "filled" "partial")
      })
    )
    
    (map-set energy-orders
      { order-id: sell-order-id }
      (merge sell-order {
        filled-amount: (+ (get filled-amount sell-order) trade-amount),
        status: (if (is-eq (+ (get filled-amount sell-order) trade-amount) (get energy-amount sell-order)) "filled" "partial")
      })
    )
    
    (var-set trade-id-nonce new-trade-id)
    (var-set total-volume-traded (+ (var-get total-volume-traded) trade-amount))
    (var-set market-price (get price-per-unit buy-order))
    (ok new-trade-id)
  )
)

;; Issue renewable energy certificate
(define-public (issue-rec (energy-source (string-ascii 20)) (energy-amount uint))
  (let
    (
      (new-rec-id (+ (var-get rec-id-nonce) u1))
      (balance (unwrap! (map-get? trader-balances { trader: tx-sender }) err-not-found))
    )
    (asserts! (>= (get total-sold balance) energy-amount) err-invalid-input)
    (map-set renewable-energy-certificates
      { rec-id: new-rec-id }
      {
        owner: tx-sender,
        energy-source: energy-source,
        energy-amount: energy-amount,
        issue-date: stacks-block-height,
        verification-status: true,
        transferred: false
      }
    )
    (var-set rec-id-nonce new-rec-id)
    (ok new-rec-id)
  )
)

;; Transfer REC to another user
(define-public (transfer-rec (rec-id uint) (recipient principal))
  (let
    (
      (rec (unwrap! (map-get? renewable-energy-certificates { rec-id: rec-id }) err-not-found))
    )
    (asserts! (is-eq (get owner rec) tx-sender) err-unauthorized)
    (asserts! (not (get transferred rec)) err-already-exists)
    (map-set renewable-energy-certificates
      { rec-id: rec-id }
      (merge rec {
        owner: recipient,
        transferred: true
      })
    )
    (ok true)
  )
)

;; Record grid service contribution
(define-public (record-grid-contribution (period uint) (contribution-amount uint))
  (let
    (
      (reward-points (/ (* contribution-amount u10) u100))
      (reward-amount (* reward-points u5))
    )
    (map-set grid-service-rewards
      { participant: tx-sender, period: period }
      {
        contribution-amount: contribution-amount,
        reward-points: reward-points,
        reward-amount: reward-amount,
        claimed: false
      }
    )
    (ok reward-points)
  )
)

;; Claim grid service rewards
(define-public (claim-grid-rewards (period uint))
  (let
    (
      (rewards (unwrap! (map-get? grid-service-rewards { participant: tx-sender, period: period }) err-not-found))
      (balance (unwrap! (map-get? trader-balances { trader: tx-sender }) err-not-found))
    )
    (asserts! (not (get claimed rewards)) err-already-exists)
    (map-set grid-service-rewards
      { participant: tx-sender, period: period }
      (merge rewards { claimed: true })
    )
    (map-set trader-balances
      { trader: tx-sender }
      (merge balance {
        payment-balance: (+ (get payment-balance balance) (get reward-amount rewards))
      })
    )
    (ok (get reward-amount rewards))
  )
)

;; Cancel order
(define-public (cancel-order (order-id uint))
  (let
    (
      (order (unwrap! (map-get? energy-orders { order-id: order-id }) err-not-found))
      (balance (unwrap! (map-get? trader-balances { trader: tx-sender }) err-not-found))
      (unfilled-amount (- (get energy-amount order) (get filled-amount order)))
    )
    (asserts! (is-eq (get trader order) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status order) "open") err-order-filled)
    
    (if (is-eq (get order-type order) "sell")
      (map-set trader-balances
        { trader: tx-sender }
        (merge balance { energy-balance: (+ (get energy-balance balance) unfilled-amount) })
      )
      (map-set trader-balances
        { trader: tx-sender }
        (merge balance { payment-balance: (+ (get payment-balance balance) (calculate-total-cost unfilled-amount (get price-per-unit order))) })
      )
    )
    
    (map-set energy-orders
      { order-id: order-id }
      (merge order { status: "cancelled" })
    )
    (ok true)
  )
)

;; Update market price
(define-public (update-market-price (new-price uint))
  (begin
    (asserts! (is-owner) err-owner-only)
    (var-set market-price new-price)
    (ok true)
  )
)

;; Record price history
(define-public (record-price-history (timestamp uint) (opening uint) (closing uint) (high uint) (low uint) (volume uint))
  (begin
    (asserts! (is-owner) err-owner-only)
    (map-set price-history
      { timestamp: timestamp }
      {
        opening-price: opening,
        closing-price: closing,
        high-price: high,
        low-price: low,
        volume: volume
      }
    )
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-order (order-id uint))
  (map-get? energy-orders { order-id: order-id })
)

(define-read-only (get-trade (trade-id uint))
  (map-get? completed-trades { trade-id: trade-id })
)

(define-read-only (get-trader-balance (trader principal))
  (map-get? trader-balances { trader: trader })
)

(define-read-only (get-rec (rec-id uint))
  (map-get? renewable-energy-certificates { rec-id: rec-id })
)

(define-read-only (get-grid-rewards (participant principal) (period uint))
  (map-get? grid-service-rewards { participant: participant, period: period })
)

(define-read-only (get-price-history (timestamp uint))
  (map-get? price-history { timestamp: timestamp })
)

(define-read-only (get-market-stats)
  {
    current-price: (var-get market-price),
    total-volume: (var-get total-volume-traded),
    total-orders: (var-get order-id-nonce),
    total-trades: (var-get trade-id-nonce)
  }
)

;; title: peer-energy-trading-marketplace
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

