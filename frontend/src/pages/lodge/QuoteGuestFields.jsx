import { isIndianMobile } from './quotationKinds';

// A number as keyed or pasted ("+91 98765 43210", "098765 43210") brought down
// to its ten digits.
const toMobileDigits = (value) => {
  let digits = value.replace(/\D/g, '');
  if (digits.length > 10 && digits.startsWith('91')) digits = digits.slice(2);
  else if (digits.length > 10 && digits.startsWith('0')) digits = digits.slice(1);
  return digits.slice(0, 10);
};

// "Guest name" + "Mobile", both optional — shared by every quotation panel.
export default function GuestFields({ name, setName, phone, setPhone }) {
  const bad = phone !== '' && !isIndianMobile(phone);
  return (
    <div className="sim-fields">
      <div className="field">
        <label htmlFor="quote-guest-name">Guest name (optional)</label>
        <input id="quote-guest-name" value={name} onChange={(e) => setName(e.target.value)} maxLength={120} />
      </div>
      <div className="field">
        <label htmlFor="quote-guest-phone">Mobile (optional)</label>
        <input
          id="quote-guest-phone"
          inputMode="numeric"
          value={phone}
          onChange={(e) => setPhone(toMobileDigits(e.target.value))}
        />
        {bad && <small className="field__error">Enter a valid 10-digit mobile number.</small>}
      </div>
    </div>
  );
}

