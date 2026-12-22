class Option {
  const Option({
    required this.symbol,
    required this.strikePrice,
    required this.optionType,
    this.isTradable = true,
  });

  final String symbol;
  final double strikePrice;
  final String optionType;
  final bool isTradable;
}
