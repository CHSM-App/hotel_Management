// The booking form registers here how to leave for a customer's credit statement and come back: it parks what
// is typed as a draft first, so Back lands on the same booking, filled in. The pending-credit notice calls it
// when there is one; anywhere else the link just navigates.
let opener = null;
export const setCreditOpener = (fn) => {
  opener = fn;
};
export const getCreditOpener = () => opener;
