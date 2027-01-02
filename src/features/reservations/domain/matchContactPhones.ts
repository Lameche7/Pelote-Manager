/** Keep the same recipient list for the SMS link, clipboard and manual copy. */
export function matchContactPhones(
  contacts: ReadonlyArray<{ phone: string | null }>,
): string[] {
  const unique = new Map<string, string>();
  for (const contact of contacts) {
    const phone = contact.phone?.trim();
    if (!phone) continue;
    const digits = phone.replace(/[^0-9+]/g, "");
    if (!/^\+?\d{6,15}$/.test(digits)) continue;
    const international = digits.startsWith("00")
      ? "+" + digits.slice(2)
      : digits;
    const key = /^0[1-9]\d{8}$/.test(international)
      ? "+33" + international.slice(1)
      : international;
    if (!unique.has(key)) unique.set(key, phone);
  }
  return [...unique.values()];
}

export function matchContactSmsHref(
  contacts: ReadonlyArray<{ phone: string | null }>,
): string {
  return (
    "sms:" +
    matchContactPhones(contacts)
      .map((phone) => phone.replace(/[^+0-9]/g, ""))
      .join(",")
  );
}
