;; energy-exchange
;; Manages peer-to-peer energy trading between prosumers with dynamic pricing
;; based on supply and demand, tracks renewable energy generation and consumption
;; in real-time, processes automatic payments for energy transactions, and
;; provides carbon impact reporting for sustainable energy usage.

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INSUFFICIENT_BALANCE (err u101))
(define-constant ERR_INVALID_AMOUNT (err u102))
(define-constant ERR_TRADE_NOT_FOUND (err u103))
(define-constant ERR_TRADE_ALREADY_COMPLETED (err u104))
(define-constant ERR_SAME_USER_TRADE (err u105))
(define-constant ERR_INVALID_PRICE (err u106))
(define-constant MIN_ENERGY_UNIT u1)
(define-constant MAX_ENERGY_UNIT u10000)
(define-constant MIN_PRICE u1)
(define-constant MAX_PRICE u1000000)

;; Data Variables
(define-data-var trade-counter uint u0)
(define-data-var base-energy-price uint u50) ;; Base price in micro-STX per kWh
(define-data-var total-energy-traded uint u0)
(define-data-var total-carbon-offset uint u0)

;; Data Maps
(define-map energy-balances principal uint)
(define-map energy-generated principal uint)
(define-map energy-consumed principal uint)
(define-map carbon-credits principal uint)
(define-map user-profiles
  principal
  {
    is-prosumer: bool,
    reputation-score: uint,
    total-trades: uint,
    renewable-source: (string-ascii 20)
  }
)

(define-map energy-trades
  uint
  {
    seller: principal,
    buyer: (optional principal),
    energy-amount: uint, ;; in kWh
    price-per-kwh: uint, ;; in micro-STX
    total-price: uint,
    trade-status: (string-ascii 20),
    created-at: uint,
    completed-at: (optional uint),
    renewable-type: (string-ascii 20),
    carbon-offset: uint
  }
)

(define-map pricing-factors
  (string-ascii 20)
  {
    supply-multiplier: uint, ;; Percentage multiplier for supply
    demand-multiplier: uint, ;; Percentage multiplier for demand
    renewable-bonus: uint ;; Bonus percentage for renewable energy
  }
)

;; Private Functions

(define-private (calculate-dynamic-price (energy-amount uint) (renewable-type (string-ascii 20)))
  (let (
    (base-price (var-get base-energy-price))
    (supply-factor (default-to {supply-multiplier: u100, demand-multiplier: u100, renewable-bonus: u10}
                               (map-get? pricing-factors renewable-type)))
    (renewable-bonus (get renewable-bonus supply-factor))
    (adjusted-price (+ base-price (/ (* base-price renewable-bonus) u100)))
  )
    adjusted-price
  )
)

(define-private (calculate-carbon-offset (energy-amount uint) (renewable-type (string-ascii 20)))
  (let (
    (carbon-per-kwh (if (is-eq renewable-type "solar")
                       u500 ;; 0.5 kg CO2 offset per kWh
                       (if (is-eq renewable-type "wind")
                          u450 ;; 0.45 kg CO2 offset per kWh
                          (if (is-eq renewable-type "hydro")
                             u400 ;; 0.4 kg CO2 offset per kWh
                             u300)))) ;; Default renewable offset
  )
    (* energy-amount carbon-per-kwh)
  )
)

(define-private (update-user-reputation (user principal) (successful-trade bool))
  (let (
    (current-profile (default-to 
                      {is-prosumer: false, reputation-score: u100, total-trades: u0, renewable-source: "none"}
                      (map-get? user-profiles user)))
    (current-reputation (get reputation-score current-profile))
    (new-reputation (if successful-trade
                       (+ current-reputation u5)
                       (if (> current-reputation u5)
                          (- current-reputation u5)
                          u0)))
    (new-total-trades (+ (get total-trades current-profile) u1))
  )
    (map-set user-profiles user
      (merge current-profile 
             {reputation-score: new-reputation, total-trades: new-total-trades}))
  )
)

(define-private (transfer-energy-payment (seller principal) (buyer principal) (amount uint))
  (stx-transfer? amount buyer seller)
)

;; Public Functions

(define-public (register-prosumer (renewable-source (string-ascii 20)))
  (let (
    (existing-profile (map-get? user-profiles tx-sender))
  )
    (if (is-some existing-profile)
        (ok false) ;; Already registered
        (begin
          (map-set user-profiles tx-sender
            {is-prosumer: true, 
             reputation-score: u100, 
             total-trades: u0, 
             renewable-source: renewable-source})
          (map-set energy-balances tx-sender u0)
          (map-set energy-generated tx-sender u0)
          (map-set energy-consumed tx-sender u0)
          (map-set carbon-credits tx-sender u0)
          (ok true)
        )
    )
  )
)

(define-public (add-energy-generation (amount uint) (renewable-type (string-ascii 20)))
  (let (
    (current-balance (default-to u0 (map-get? energy-balances tx-sender)))
    (current-generated (default-to u0 (map-get? energy-generated tx-sender)))
    (carbon-offset (calculate-carbon-offset amount renewable-type))
    (current-carbon-credits (default-to u0 (map-get? carbon-credits tx-sender)))
  )
    (asserts! (and (>= amount MIN_ENERGY_UNIT) (<= amount MAX_ENERGY_UNIT)) ERR_INVALID_AMOUNT)
    (map-set energy-balances tx-sender (+ current-balance amount))
    (map-set energy-generated tx-sender (+ current-generated amount))
    (map-set carbon-credits tx-sender (+ current-carbon-credits carbon-offset))
    (var-set total-carbon-offset (+ (var-get total-carbon-offset) carbon-offset))
    (ok true)
  )
)

(define-public (create-energy-trade (energy-amount uint) (renewable-type (string-ascii 20)))
  (let (
    (trade-id (+ (var-get trade-counter) u1))
    (seller-balance (default-to u0 (map-get? energy-balances tx-sender)))
    (price-per-kwh (calculate-dynamic-price energy-amount renewable-type))
    (total-price (* energy-amount price-per-kwh))
    (carbon-offset (calculate-carbon-offset energy-amount renewable-type))
  )
    (asserts! (>= seller-balance energy-amount) ERR_INSUFFICIENT_BALANCE)
    (asserts! (and (>= energy-amount MIN_ENERGY_UNIT) (<= energy-amount MAX_ENERGY_UNIT)) ERR_INVALID_AMOUNT)
    (asserts! (and (>= price-per-kwh MIN_PRICE) (<= price-per-kwh MAX_PRICE)) ERR_INVALID_PRICE)
    
    ;; Escrow the energy
    (map-set energy-balances tx-sender (- seller-balance energy-amount))
    
    ;; Create the trade
    (map-set energy-trades trade-id
      {
        seller: tx-sender,
        buyer: none,
        energy-amount: energy-amount,
        price-per-kwh: price-per-kwh,
        total-price: total-price,
        trade-status: "open",
        created-at: burn-block-height,
        completed-at: none,
        renewable-type: renewable-type,
        carbon-offset: carbon-offset
      })
    
    (var-set trade-counter trade-id)
    (ok trade-id)
  )
)

(define-public (purchase-energy (trade-id uint))
  (let (
    (trade (unwrap! (map-get? energy-trades trade-id) ERR_TRADE_NOT_FOUND))
    (seller (get seller trade))
    (total-price (get total-price trade))
    (energy-amount (get energy-amount trade))
    (carbon-offset (get carbon-offset trade))
    (buyer-balance (stx-get-balance tx-sender))
    (buyer-energy-balance (default-to u0 (map-get? energy-balances tx-sender)))
    (buyer-consumed (default-to u0 (map-get? energy-consumed tx-sender)))
    (buyer-carbon-credits (default-to u0 (map-get? carbon-credits tx-sender)))
  )
    (asserts! (is-eq (get trade-status trade) "open") ERR_TRADE_ALREADY_COMPLETED)
    (asserts! (not (is-eq tx-sender seller)) ERR_SAME_USER_TRADE)
    (asserts! (>= buyer-balance total-price) ERR_INSUFFICIENT_BALANCE)
    
    ;; Transfer payment to seller
    (unwrap! (transfer-energy-payment seller tx-sender total-price) ERR_INSUFFICIENT_BALANCE)
    
    ;; Transfer energy to buyer
    (map-set energy-balances tx-sender (+ buyer-energy-balance energy-amount))
    (map-set energy-consumed tx-sender (+ buyer-consumed energy-amount))
    (map-set carbon-credits tx-sender (+ buyer-carbon-credits carbon-offset))
    
    ;; Update trade status
    (map-set energy-trades trade-id
      (merge trade {buyer: (some tx-sender), 
                    trade-status: "completed", 
                    completed-at: (some burn-block-height)}))
    
    ;; Update statistics
    (var-set total-energy-traded (+ (var-get total-energy-traded) energy-amount))
    
    ;; Update reputation scores
    (update-user-reputation seller true)
    (update-user-reputation tx-sender true)
    
    (ok true)
  )
)

(define-public (cancel-trade (trade-id uint))
  (let (
    (trade (unwrap! (map-get? energy-trades trade-id) ERR_TRADE_NOT_FOUND))
    (seller (get seller trade))
    (energy-amount (get energy-amount trade))
    (seller-balance (default-to u0 (map-get? energy-balances tx-sender)))
  )
    (asserts! (is-eq tx-sender seller) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get trade-status trade) "open") ERR_TRADE_ALREADY_COMPLETED)
    
    ;; Return escrowed energy to seller
    (map-set energy-balances tx-sender (+ seller-balance energy-amount))
    
    ;; Update trade status
    (map-set energy-trades trade-id
      (merge trade {trade-status: "cancelled"}))
    
    (ok true)
  )
)

(define-public (update-base-price (new-price uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (and (>= new-price MIN_PRICE) (<= new-price MAX_PRICE)) ERR_INVALID_PRICE)
    (var-set base-energy-price new-price)
    (ok true)
  )
)

(define-public (set-pricing-factors (renewable-type (string-ascii 20)) 
                                   (supply-mult uint) 
                                   (demand-mult uint) 
                                   (renewable-bonus uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (map-set pricing-factors renewable-type
      {
        supply-multiplier: supply-mult,
        demand-multiplier: demand-mult,
        renewable-bonus: renewable-bonus
      })
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-energy-balance (user principal))
  (default-to u0 (map-get? energy-balances user))
)

(define-read-only (get-user-profile (user principal))
  (map-get? user-profiles user)
)

(define-read-only (get-trade-details (trade-id uint))
  (map-get? energy-trades trade-id)
)

(define-read-only (get-carbon-credits (user principal))
  (default-to u0 (map-get? carbon-credits user))
)

(define-read-only (get-total-energy-traded)
  (var-get total-energy-traded)
)

(define-read-only (get-total-carbon-offset)
  (var-get total-carbon-offset)
)

(define-read-only (get-base-energy-price)
  (var-get base-energy-price)
)

(define-read-only (get-energy-stats (user principal))
  {
    generated: (default-to u0 (map-get? energy-generated user)),
    consumed: (default-to u0 (map-get? energy-consumed user)),
    balance: (default-to u0 (map-get? energy-balances user)),
    carbon-credits: (default-to u0 (map-get? carbon-credits user))
  }
)

