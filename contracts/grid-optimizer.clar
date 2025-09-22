;; grid-optimizer
;; Balances energy supply and demand across the community grid using predictive algorithms,
;; incentivizes energy storage during peak production periods, manages emergency power
;; distribution during outages, and coordinates with utility companies for seamless grid integration.

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_INSUFFICIENT_STORAGE (err u201))
(define-constant ERR_INVALID_CAPACITY (err u202))
(define-constant ERR_GRID_OVERLOAD (err u203))
(define-constant ERR_EMERGENCY_ACTIVE (err u204))
(define-constant ERR_INVALID_NODE (err u205))
(define-constant ERR_STORAGE_FULL (err u206))
(define-constant ERR_NO_EMERGENCY (err u207))
(define-constant MIN_STORAGE_CAPACITY u1)
(define-constant MAX_STORAGE_CAPACITY u50000)
(define-constant EMERGENCY_THRESHOLD u10) ;; Percentage of grid capacity
(define-constant PEAK_PRODUCTION_BONUS u20) ;; 20% bonus for peak storage
(define-constant GRID_STABILITY_THRESHOLD u85) ;; 85% stability required

;; Data Variables
(define-data-var grid-load uint u0) ;; Current grid load percentage
(define-data-var total-storage-capacity uint u0)
(define-data-var total-stored-energy uint u0)
(define-data-var emergency-mode bool false)
(define-data-var grid-stability-score uint u100) ;; 0-100 percentage
(define-data-var prediction-accuracy uint u85) ;; AI prediction accuracy
(define-data-var peak-production-time uint u0) ;; Block height of peak production
(define-data-var incentive-pool uint u0) ;; STX pool for storage incentives

;; Data Maps
(define-map storage-nodes
  principal
  {
    capacity: uint, ;; in kWh
    stored-energy: uint,
    efficiency-rating: uint, ;; 0-100 percentage
    last-updated: uint,
    node-type: (string-ascii 20), ;; battery, pumped-hydro, etc.
    priority-level: uint ;; 1-5 (5 highest priority)
  }
)

(define-map grid-zones
  uint ;; zone-id
  {
    zone-name: (string-ascii 30),
    current-load: uint,
    max-capacity: uint,
    connected-nodes: (list 10 principal),
    emergency-backup: uint,
    stability-score: uint
  }
)

(define-map load-predictions
  uint ;; hour of day (0-23)
  {
    predicted-demand: uint,
    predicted-supply: uint,
    confidence-level: uint,
    historical-accuracy: uint,
    last-updated: uint
  }
)

(define-map emergency-protocols
  uint ;; protocol-id
  {
    protocol-name: (string-ascii 30),
    trigger-condition: uint,
    action-sequence: (list 5 uint),
    priority-zones: (list 3 uint),
    recovery-time: uint,
    is-active: bool
  }
)

(define-map utility-connections
  principal ;; utility company
  {
    company-name: (string-ascii 40),
    connection-capacity: uint,
    reliability-score: uint,
    contract-terms: (string-ascii 50),
    last-interaction: uint,
    is-active: bool
  }
)

(define-map storage-incentives
  principal
  {
    total-earned: uint,
    peak-storage-bonus: uint,
    stability-contribution: uint,
    last-payout: uint,
    performance-rating: uint
  }
)

;; Private Functions

(define-private (min-uint (a uint) (b uint))
  (if (<= a b) a b)
)

(define-private (calculate-storage-incentive (node principal) (energy-stored uint) (is-peak-time bool))
  (let (
    (node-info (unwrap! (map-get? storage-nodes node) u0))
    (efficiency (get efficiency-rating node-info))
    (priority (get priority-level node-info))
    (base-reward (/ (* energy-stored efficiency) u100))
    (priority-bonus (/ (* base-reward priority) u10))
    (peak-bonus (if is-peak-time
                   (/ (* base-reward PEAK_PRODUCTION_BONUS) u100)
                   u0))
  )
    (+ base-reward priority-bonus peak-bonus)
  )
)

(define-private (update-grid-stability)
  (let (
    (current-load (var-get grid-load))
    (storage-ratio (if (> (var-get total-storage-capacity) u0)
                     (/ (* (var-get total-stored-energy) u100) (var-get total-storage-capacity))
                     u0))
    (load-factor (if (<= current-load u80) u100 (- u100 (- current-load u80))))
    (storage-factor (* storage-ratio u1))
    (new-stability (/ (+ load-factor storage-factor) u2))
  )
    (var-set grid-stability-score (min-uint new-stability u100))
    new-stability
  )
)

(define-private (check-emergency-conditions)
  (let (
    (current-stability (var-get grid-stability-score))
    (current-load (var-get grid-load))
    (available-storage (- (var-get total-storage-capacity) (var-get total-stored-energy)))
  )
    (or 
      (< current-stability GRID_STABILITY_THRESHOLD)
      (> current-load u95)
      (and (> current-load u85) (< available-storage u1000))
    )
  )
)

(define-private (distribute-emergency-power (zone-id uint) (required-power uint))
  (let (
    (zone-info (unwrap! (map-get? grid-zones zone-id) false))
    (backup-capacity (get emergency-backup zone-info))
  )
    (if (>= backup-capacity required-power)
        (begin
          (map-set grid-zones zone-id
            (merge zone-info {emergency-backup: (- backup-capacity required-power)}))
          true
        )
        false
    )
  )
)

(define-private (predict-grid-load (hour uint))
  (let (
    (prediction-data (default-to 
                      {predicted-demand: u5000, predicted-supply: u4500, 
                       confidence-level: u75, historical-accuracy: u80, last-updated: u0}
                      (map-get? load-predictions hour)))
    (base-demand (get predicted-demand prediction-data))
    (supply-forecast (get predicted-supply prediction-data))
    (accuracy-factor (get historical-accuracy prediction-data))
  )
    {
      demand: (+ base-demand (/ (* base-demand (- u100 accuracy-factor)) u200)),
      supply: supply-forecast,
      net-load: (if (> base-demand supply-forecast) 
                   (- base-demand supply-forecast) 
                   u0)
    }
  )
)

;; Public Functions

(define-public (register-storage-node (capacity uint) (node-type (string-ascii 20)) (efficiency uint))
  (let (
    (existing-node (map-get? storage-nodes tx-sender))
  )
    (asserts! (and (>= capacity MIN_STORAGE_CAPACITY) (<= capacity MAX_STORAGE_CAPACITY)) ERR_INVALID_CAPACITY)
    (asserts! (and (>= efficiency u1) (<= efficiency u100)) ERR_INVALID_CAPACITY)
    
    (if (is-some existing-node)
        (ok false) ;; Already registered
        (begin
          (map-set storage-nodes tx-sender
            {
              capacity: capacity,
              stored-energy: u0,
              efficiency-rating: efficiency,
              last-updated: burn-block-height,
              node-type: node-type,
              priority-level: u3 ;; Default medium priority
            })
          (map-set storage-incentives tx-sender
            {
              total-earned: u0,
              peak-storage-bonus: u0,
              stability-contribution: u0,
              last-payout: u0,
              performance-rating: u100
            })
          (var-set total-storage-capacity (+ (var-get total-storage-capacity) capacity))
          (ok true)
        )
    )
  )
)

(define-public (store-energy (amount uint))
  (let (
    (node-info (unwrap! (map-get? storage-nodes tx-sender) ERR_INVALID_NODE))
    (current-stored (get stored-energy node-info))
    (node-capacity (get capacity node-info))
    (available-capacity (- node-capacity current-stored))
    (is-peak-time (> burn-block-height (+ (var-get peak-production-time) u10)))
  )
    (asserts! (>= available-capacity amount) ERR_STORAGE_FULL)
    
    ;; Update storage
    (map-set storage-nodes tx-sender
      (merge node-info {
        stored-energy: (+ current-stored amount),
        last-updated: burn-block-height
      }))
    
    ;; Update global storage
    (var-set total-stored-energy (+ (var-get total-stored-energy) amount))
    
    ;; Calculate and award incentive
    (let (
      (incentive-amount (calculate-storage-incentive tx-sender amount is-peak-time))
      (current-incentives (default-to 
                           {total-earned: u0, peak-storage-bonus: u0, stability-contribution: u0, 
                            last-payout: u0, performance-rating: u100}
                           (map-get? storage-incentives tx-sender)))
    )
      (map-set storage-incentives tx-sender
        (merge current-incentives {
          total-earned: (+ (get total-earned current-incentives) incentive-amount),
          peak-storage-bonus: (if is-peak-time 
                                (+ (get peak-storage-bonus current-incentives) incentive-amount)
                                (get peak-storage-bonus current-incentives)),
          last-payout: burn-block-height
        }))
      
      ;; Transfer incentive if pool has funds
      (begin
        (if (>= (var-get incentive-pool) incentive-amount)
            (begin
              (var-set incentive-pool (- (var-get incentive-pool) incentive-amount))
              (unwrap-panic (stx-transfer? incentive-amount (as-contract tx-sender) tx-sender))
            )
            true
        )
        true
      )
    )
    
    ;; Update grid stability and return
    (update-grid-stability)
    (ok true)
  )
)

(define-public (release-stored-energy (amount uint))
  (let (
    (node-info (unwrap! (map-get? storage-nodes tx-sender) ERR_INVALID_NODE))
    (current-stored (get stored-energy node-info))
  )
    (asserts! (>= current-stored amount) ERR_INSUFFICIENT_STORAGE)
    
    ;; Update storage
    (map-set storage-nodes tx-sender
      (merge node-info {
        stored-energy: (- current-stored amount),
        last-updated: burn-block-height
      }))
    
    ;; Update global storage
    (var-set total-stored-energy (- (var-get total-stored-energy) amount))
    
    ;; Update grid stability and return
    (update-grid-stability)
    (ok true)
  )
)

(define-public (trigger-emergency-mode (protocol-id uint))
  (let (
    (protocol (unwrap! (map-get? emergency-protocols protocol-id) ERR_NO_EMERGENCY))
    (emergency-needed (check-emergency-conditions))
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! emergency-needed ERR_NO_EMERGENCY)
    
    (var-set emergency-mode true)
    
    ;; Activate emergency protocol
    (map-set emergency-protocols protocol-id
      (merge protocol {is-active: true}))
    
    (ok true)
  )
)

(define-public (resolve-emergency)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (var-get emergency-mode) ERR_NO_EMERGENCY)
    
    (var-set emergency-mode false)
    (update-grid-stability)
    (ok true)
  )
)

(define-public (update-load-prediction (hour uint) (demand uint) (supply uint) (confidence uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (<= hour u23) ERR_INVALID_CAPACITY)
    
    (map-set load-predictions hour
      {
        predicted-demand: demand,
        predicted-supply: supply,
        confidence-level: confidence,
        historical-accuracy: (var-get prediction-accuracy),
        last-updated: burn-block-height
      })
    
    ;; Update peak production time if this is a high supply hour
    (begin
      (if (> supply (* demand u11 (/ u1 u10))) ;; Supply > 110% of demand
          (var-set peak-production-time burn-block-height)
          true
      )
      (ok true)
    )
  )
)

(define-public (register-utility-company (company-name (string-ascii 40)) (capacity uint) (terms (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    (map-set utility-connections tx-sender
      {
        company-name: company-name,
        connection-capacity: capacity,
        reliability-score: u100,
        contract-terms: terms,
        last-interaction: burn-block-height,
        is-active: true
      })
    
    (ok true)
  )
)

(define-public (add-incentive-funds)
  (let (
    (amount (stx-get-balance tx-sender))
  )
    (if (> amount u0)
        (begin
          (unwrap! (stx-transfer? amount tx-sender (as-contract tx-sender)) ERR_INSUFFICIENT_STORAGE)
          (var-set incentive-pool (+ (var-get incentive-pool) amount))
          (ok true)
        )
        (ok false)
    )
  )
)

;; Read-only Functions

(define-read-only (get-storage-node-info (node principal))
  (map-get? storage-nodes node)
)

(define-read-only (get-grid-status)
  {
    load: (var-get grid-load),
    stability: (var-get grid-stability-score),
    emergency-mode: (var-get emergency-mode),
    total-storage: (var-get total-stored-energy),
    total-capacity: (var-get total-storage-capacity)
  }
)

(define-read-only (get-load-prediction (hour uint))
  (predict-grid-load hour)
)

(define-read-only (get-storage-incentives (node principal))
  (map-get? storage-incentives node)
)

(define-read-only (get-zone-info (zone-id uint))
  (map-get? grid-zones zone-id)
)

(define-read-only (get-emergency-protocols (protocol-id uint))
  (map-get? emergency-protocols protocol-id)
)

(define-read-only (get-utility-connection (utility principal))
  (map-get? utility-connections utility)
)

(define-read-only (calculate-optimal-storage-time)
  {
    next-peak-time: (+ (var-get peak-production-time) u144), ;; Predict next peak
    recommended-storage: (/ (var-get total-storage-capacity) u4), ;; 25% of capacity
    incentive-multiplier: (if (> burn-block-height (+ (var-get peak-production-time) u10)) u120 u100)
  }
)

(define-read-only (get-grid-efficiency)
  (let (
    (storage-utilization (if (> (var-get total-storage-capacity) u0)
                           (/ (* (var-get total-stored-energy) u100) (var-get total-storage-capacity))
                           u0))
    (stability-score (var-get grid-stability-score))
  )
    {
      storage-efficiency: storage-utilization,
      grid-stability: stability-score,
      overall-efficiency: (/ (+ storage-utilization stability-score) u2),
      prediction-accuracy: (var-get prediction-accuracy)
    }
  )
)

