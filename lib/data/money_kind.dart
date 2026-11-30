/// Money kinds are kept apart everywhere in the panel:
///  * real money in / out goes through a payment provider or bank;
///  * Schatz (SFZ) is the internal currency moved on the SchatzApp ledger.
library;

enum MoneyKind { fiatIn, fiatOut, internal, service }

extension MoneyKindX on MoneyKind {
  String get label => switch (this) {
    MoneyKind.fiatIn => 'Real money in',
    MoneyKind.fiatOut => 'Real money out',
    MoneyKind.internal => 'Internal Schatz',
    MoneyKind.service => 'Service purchase',
  };
}
