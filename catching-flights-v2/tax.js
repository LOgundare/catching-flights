/* Ontario take-home pay estimate, 2026 tax year.
   Figures: CRA and Ontario 2026 indexed amounts (federal 14/20.5/26/29/33%,
   Ontario 5.05/9.15/11.16/12.16/13.16%, CPP 5.95% to $74,600 + CPP2 4% to $85,000,
   EI 1.63% to $68,900, Ontario surtax and Health Premium).
   Leaves out Ontario's low-income tax reduction, RRSP and other personal credits. */
(function (g) {
  var FED = [[58523, 0.14], [117045, 0.205], [181440, 0.26], [258482, 0.29], [Infinity, 0.33]];
  var ON = [[53891, 0.0505], [107785, 0.0915], [150000, 0.1116], [220000, 0.1216], [Infinity, 0.1316]];

  function bracketTax(income, table) {
    var tax = 0, prev = 0;
    for (var i = 0; i < table.length; i++) {
      var top = table[i][0], rate = table[i][1];
      if (income > prev) tax += (Math.min(income, top) - prev) * rate;
      prev = top;
    }
    return tax;
  }

  function healthPremium(t) {
    if (t <= 20000) return 0;
    if (t <= 36000) return Math.min(300, (t - 20000) * 0.06);
    if (t <= 48000) return 300 + Math.min(150, (t - 36000) * 0.06);
    if (t <= 72000) return 450 + Math.min(150, (t - 48000) * 0.25);
    if (t <= 200000) return 600 + Math.min(150, (t - 72000) * 0.25);
    return 750 + Math.min(150, (t - 200000) * 0.25);
  }

  function takeHome(gross) {
    gross = Math.max(0, Number(gross) || 0);
    var cpp1 = Math.max(0, Math.min(gross, 74600) - 3500) * 0.0595;
    var cpp2 = Math.max(0, Math.min(gross, 85000) - 74600) * 0.04;
    var ei = Math.min(gross, 68900) * 0.0163;
    var cppEnhanced = cpp1 * (1 / 5.95) + cpp2; // deducted from income
    var cppBase = cpp1 - cpp1 * (1 / 5.95);      // claimed as a credit
    var taxable = Math.max(0, gross - cppEnhanced);

    var bpa = 16452;
    if (taxable > 258482) bpa = 14829;
    else if (taxable > 181440) bpa = 16452 - (taxable - 181440) * (16452 - 14829) / (258482 - 181440);
    var cea = Math.min(1501, gross);
    var federal = Math.max(0, bracketTax(taxable, FED) - 0.14 * (bpa + cea + cppBase + ei));

    var onBasic = Math.max(0, bracketTax(taxable, ON) - 0.0505 * (12989 + cppBase + ei));
    var surtax = 0.2 * Math.max(0, onBasic - 5818) + 0.36 * Math.max(0, onBasic - 7446);
    var ohp = healthPremium(taxable);
    var ontario = onBasic + surtax;

    var cpp = cpp1 + cpp2;
    var net = gross - cpp - ei - federal - ontario - ohp;
    return {
      gross: gross, cpp: cpp, ei: ei, federal: federal, ontario: ontario, ohp: ohp,
      totalTax: federal + ontario + ohp, net: net,
      monthly: net / 12, biweekly: net / 26
    };
  }

  /* Months to pay off a debt; Infinity if the payment never covers interest. */
  function payoff(balance, apr, payment) {
    balance = Number(balance) || 0; apr = Number(apr) || 0; payment = Number(payment) || 0;
    if (balance <= 0) return { months: 0, interest: 0 };
    var r = apr / 100 / 12;
    if (payment <= 0 || payment <= balance * r) return { months: Infinity, interest: Infinity };
    var n = r === 0 ? balance / payment : -Math.log(1 - r * balance / payment) / Math.log(1 + r);
    var months = Math.ceil(n - 1e-9);
    return { months: months, interest: Math.max(0, payment * n - balance) };
  }

  var api = { takeHome: takeHome, payoff: payoff };
  g.TravelMath = api;
  if (typeof module !== "undefined") module.exports = api;
})(typeof window !== "undefined" ? window : this);
