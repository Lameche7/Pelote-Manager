export function buildRegistrationClubCopy(clubName?: string | null) {
  const name = clubName?.trim();
  return {
    memberTitle: name
      ? `Avec licence au ${name}`
      : "Avec une licence enregistrée dans Pilotoki",
    memberDescription:
      "Je rattache mon compte avec mon numéro de licence, même si ma licence est enregistrée dans un autre club Pilotoki.",
    accountTitle: name
      ? `Sans licence au ${name}`
      : "Sans licence enregistrée dans Pilotoki",
    accountDescription:
      "Je crée un compte sans rattachement de licence. PILOTOKI pourra aussi retrouver mes participations à des tournois.",
  };
}
