import Std

namespace VeilFlap

structure Bid where
  price : Nat
  quantity : Nat
  deriving Repr

/-- Input is the contract's ranked reveal list (descending price, ascending address on ties).
The Solidity sorting and the EVM are outside this model. -/
def fill (remaining cap quantity : Nat) : Nat := min (min quantity cap) remaining

def allocate (cap : Nat) : Nat → List Bid → List Nat
  | _, [] => []
  | remaining, b :: bs =>
      let f := fill remaining cap b.quantity
      f :: allocate cap (remaining - f) bs

/-- The price of the fill that exhausts inventory, or the reserve if none does. -/
def clearing (cap reserve : Nat) : Nat → List Bid → Nat
  | _, [] => reserve
  | remaining, b :: bs =>
      let f := fill remaining cap b.quantity
      if remaining = 0 then reserve
      else if f = remaining then b.price
      else clearing cap reserve (remaining - f) bs

structure Position where
  deposit : Nat
  filled : Nat
  deriving Repr

def paid (price : Nat) (p : Position) : Nat := p.filled * price
def refund (price : Nat) (p : Position) : Nat := p.deposit - paid price p
def affordable (price : Nat) (p : Position) : Prop := paid price p ≤ p.deposit

def positions (deposit : Nat) (fills : List Nat) : List Position :=
  fills.map fun f => ⟨deposit, f⟩

/-- Local balance projection of an already-settled commitment. Asset transfers are atomic;
failed external calls are outside the successful transition. -/
structure ClaimState where
  claimed : Bool
  gateQuote : Nat
  bidderQuote : Nat
  gateLots : Nat
  recipientLots : Nat
  deriving DecidableEq, Repr

def claim (price : Nat) (p : Position) (s : ClaimState) : Option ClaimState :=
  if s.claimed || decide (s.gateQuote < refund price p) || decide (s.gateLots < p.filled) then none
  else some ⟨true, s.gateQuote - refund price p, s.bidderQuote + refund price p,
    s.gateLots - p.filled, s.recipientLots + p.filled⟩

def attemptClaim (price : Nat) (p : Position) (s : ClaimState) : ClaimState :=
  (claim price p s).getD s

end VeilFlap
