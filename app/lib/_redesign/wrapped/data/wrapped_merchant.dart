// Banks also use "receiver" for a till, a biller or a shop owner's full name.
final _purchase = RegExp(
  r'\b(?:purchas(?:e[sd]?|ing)|bought|buy(?:ing)?|goods|merchants?|shops?|'
  r'fuel|tickets?|bills?|billing|biller|paybill|billpay(?:ment)?|'
  r'p\.?o\.?s|point[\s-]*of[\s-]*sale|e[\s-]*com(?:merce|m)?|qr|santimpay|'
  r'airtime|recharged?|top[\s-]*up|bundle|package|school\s+fees?|'
  r'(?:utility|online)\s+payment|insurance|donated|'
  r'kaffaltanii(?:rtu)?|meeshaa\s+bittaniif|malipo)\b'
  r'|\btill(?:\b|(?=\d))|branchreceipt/|[?&]voucher='
  r'|\bdebited\s+for\b|\blocked\s+from\s+your\s+account\b'
  // M-PESA and Telebirr use "paid" for purchases and "sent" or "transferred" for P2P.
  r'|\bpaid\s+(?:for\b|(?:ETB|Birr|Ksh|Br\.?)?\s*[\d,.]+)'
  r'|\bpaid\s+to\b|\bpayment\s+(?:for|to|(?:reference\s+)?number)\b',
  caseSensitive: false,
);

// A transfer can have an አገልግሎት ክፍያ (service fee) of its own.
final _amharicPurchase = RegExp(
  r'ግዢ|ግዥ|ገዝተ|መግዛት|[እዕ]ቃ|ሸቀ[ጥጦ]|ነጋዴ|ሱቅ|ቲል|ነዳጅ|ትኬት|ቲኬት|ቢል|ፖስ|'
  r'ኢ[\s-]*ኮ[ሜመ]ርስ|(?:ውሃ|መብራት|ቴሌኮም)\s*ክፍያ|'
  r'ጥቅል|አየር\s*ሰዓት|ሞልተዋል|ለግሰዋል|'
  r'ከፍለዋል|ከፍሏል|ክፍያ\s*(?:ፈ[ጽፅ]መዋል|በቴሌብር\s*ስለከፈሉ)|'
  r'ላደረጉት\s*ግብይት|በግብይት\s*ቁጥር[^።]*ተጠናቋል',
);

bool isWrappedMerchantPayment(String body) =>
    _purchase.hasMatch(body) || _amharicPurchase.hasMatch(body);
