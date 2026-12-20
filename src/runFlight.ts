export function createRunFlight() {
  let busy = false;
  return {
    isBusy: () => busy,
    tryBegin(): boolean {
      if (busy) return false;
      busy = true;
      return true;
    },
    end(): void {
      busy = false;
    },
  };
}
