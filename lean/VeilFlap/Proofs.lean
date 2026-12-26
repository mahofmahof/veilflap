import VeilFlap.Spec

namespace VeilFlap

/-- Positive fills recover the same per-unit charge, even for separately ordered input lists. -/
theorem clearing_price_uniform (price : Nat) (a b : Position)
    (ha : 0 < a.filled) (hb : 0 < b.filled) :
    paid price a / a.filled = price ∧ paid price b / b.filled = price := by
  constructor
  · rw [paid, Nat.mul_comm, Nat.mul_div_cancel _ ha]
  · rw [paid, Nat.mul_comm, Nat.mul_div_cancel _ hb]

theorem refund_conservation (price : Nat) (p : Position) (h : affordable price p) :
    paid price p + refund price p = p.deposit := by
  exact Nat.add_sub_of_le h

theorem pool_solvency (price : Nat) (ps : List Position)
    (h : ∀ p ∈ ps, affordable price p) :
    (ps.map (paid price)).sum + (ps.map (refund price)).sum = (ps.map Position.deposit).sum := by
  induction ps with
  | nil => simp
  | cons p ps ih =>
    have hp := refund_conservation price p (h p (by simp))
    have hs := ih (fun q hq => h q (by simp [hq]))
    simp only [List.map_cons, List.sum_cons]
    omega

theorem cap_invariant (cap supply : Nat) (ranked : List Bid) :
    (∀ f ∈ allocate cap supply ranked, f ≤ cap) ∧ (allocate cap supply ranked).sum ≤ supply := by
  induction ranked generalizing supply with
  | nil => simp [allocate]
  | cons b bs ih =>
    let f := fill supply cap b.quantity
    have hcap : f ≤ cap := Nat.le_trans (Nat.min_le_left ..) (Nat.min_le_right ..)
    have hremain : f ≤ supply := Nat.min_le_right ..
    have ⟨hc, hs⟩ := ih (supply - f)
    change (∀ x ∈ f :: allocate cap (supply - f) bs, x ≤ cap) ∧
      (f :: allocate cap (supply - f) bs).sum ≤ supply
    constructor
    · intro x hx
      rcases List.mem_cons.mp hx with rfl | ht
      · exact hcap
      · exact hc x ht
    · simp only [List.sum_cons]
      omega

/-- The clearing price never exceeds any common upper bound on the reserve and ranked bids. -/
private theorem clearing_le (cap reserve remaining upper : Nat) (bs : List Bid)
    (hr : reserve ≤ upper) (hb : ∀ b ∈ bs, b.price ≤ upper) :
    clearing cap reserve remaining bs ≤ upper := by
  induction bs generalizing remaining with
  | nil => exact hr
  | cons b bs ih =>
    simp only [clearing]
    split
    · exact hr
    · split
      · exact hb b (by simp)
      · exact ih _ (fun x hx => hb x (by simp [hx]))

/-- Reserve and deposit validation from reveal, plus the sort order, imply affordability of
all allocated positions for the exact marginal-price rule. -/
theorem allocated_affordable (cap reserve supply deposit : Nat) (bs : List Bid)
    (ordered : bs.Pairwise (fun a b => b.price ≤ a.price))
    (valid : ∀ b ∈ bs, reserve ≤ b.price ∧ b.quantity * b.price ≤ deposit) :
    ∀ p ∈ positions deposit (allocate cap supply bs), affordable (clearing cap reserve supply bs) p := by
  induction bs generalizing supply with
  | nil => simp [positions, allocate]
  | cons b bs ih =>
    let f := fill supply cap b.quantity
    have ⟨head, tail⟩ := List.pairwise_cons.mp ordered
    have ⟨hres, hdeposit⟩ := valid b (by simp)
    have htail (x : Bid) (hx : x ∈ bs) := valid x (by simp [hx])
    intro p hp
    change p ∈ (⟨deposit, f⟩ : Position) :: positions deposit (allocate cap (supply - f) bs) at hp
    have priceBound : clearing cap reserve supply (b :: bs) ≤ b.price :=
      clearing_le cap reserve supply b.price (b :: bs) hres (by
        intro x hx
        rcases List.mem_cons.mp hx with rfl | hx
        · exact Nat.le_refl _
        · exact head x hx)
    rcases List.mem_cons.mp hp with rfl | hp
    · exact Nat.le_trans (Nat.mul_le_mul (Nat.le_trans (Nat.min_le_left ..) (Nat.min_le_left ..)) priceBound) hdeposit
    · have hzero (xs : List Bid) {p : Position} (hx : p ∈ positions deposit (allocate cap 0 xs)) : p.filled = 0 := by
        induction xs with
        | nil => simp [positions, allocate] at hx
        | cons x xs ih0 =>
          simp [positions, allocate, fill] at hx
          rcases hx with rfl | hx
          · rfl
          · exact ih0 (List.mem_map.mpr hx)
      by_cases hz : supply = 0
      · have hleft : supply - f = 0 := by omega
        rw [hleft] at hp
        simp [affordable, paid, hzero bs hp]
      · by_cases hf : f = supply
        · have hleft : supply - f = 0 := by omega
          rw [hleft] at hp
          simp [affordable, paid, hzero bs hp]
        · have hm : clearing cap reserve supply (b :: bs) = clearing cap reserve (supply - f) bs := by
            change (if supply = 0 then reserve else if f = supply then b.price
              else clearing cap reserve (supply - f) bs) = _
            simp [hz, hf]
          rw [hm]
          exact ih _ tail htail p hp

theorem settlement_solvency (cap reserve supply deposit : Nat) (bs : List Bid)
    (ordered : bs.Pairwise (fun a b => b.price ≤ a.price))
    (valid : ∀ b ∈ bs, reserve ≤ b.price ∧ b.quantity * b.price ≤ deposit)
    (unrevealed : Nat) :
    let price := clearing cap reserve supply bs
    let ps := positions deposit (allocate cap supply bs ++ List.replicate unrevealed 0)
    (ps.map (paid price)).sum + (ps.map (refund price)).sum = (ps.map Position.deposit).sum := by
  dsimp only
  apply pool_solvency
  intro p hp
  obtain ⟨f, hf, rfl⟩ := List.mem_map.mp hp
  rcases List.mem_append.mp hf with ha | hn
  · exact allocated_affordable cap reserve supply deposit bs ordered valid _ (List.mem_map.mpr ⟨f, ha, rfl⟩)
  · have hz : f = 0 := (List.eq_of_mem_replicate hn)
    simp [affordable, paid, hz]


theorem no_double_claim (price : Nat) (p : Position) (s s' : ClaimState)
    (h : claim price p s = some s') :
    s'.claimed = true ∧ claim price p s' = none ∧ attemptClaim price p s' = s' := by
  unfold claim at h
  split at h
  · contradiction
  · injection h with eq
    subst s'
    simp [claim, attemptClaim]

/-- Every candidate clearing price respects the reserve, even before imposing sort order. -/
theorem clearing_at_least_reserve (cap reserve supply : Nat) (bs : List Bid)
    (valid : ∀ b ∈ bs, reserve ≤ b.price) : reserve ≤ clearing cap reserve supply bs := by
  induction bs generalizing supply with
  | nil => exact Nat.le_refl _
  | cons b bs ih =>
    simp only [clearing]
    split
    · exact Nat.le_refl _
    · split
      · exact valid b (by simp)
      · exact ih _ (fun x hx => valid x (by simp [hx]))

/-- A successful claim moves quote and lots without changing either modeled total. -/
theorem claim_balance_conservation (price : Nat) (p : Position) (s s' : ClaimState)
    (h : claim price p s = some s') :
    s'.gateQuote + s'.bidderQuote = s.gateQuote + s.bidderQuote ∧
      s'.gateLots + s'.recipientLots = s.gateLots + s.recipientLots := by
  unfold claim at h
  split at h
  · contradiction
  · rename_i hguard
    injection h with eq
    subst s'
    simp only [Bool.or_eq_true, decide_eq_true_eq, not_or, Nat.not_lt] at hguard
    constructor <;> dsimp <;> omega

end VeilFlap
