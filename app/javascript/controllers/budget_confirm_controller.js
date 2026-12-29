import { Controller } from "@hotwired/stimulus";

// Each amount saves itself a moment after it changes. Confirm waits for those
// saves, or an amount typed just before the click would be lost.
export default class extends Controller {
  static targets = ["confirmation"];

  initialize() {
    this.edits = new Set();
    this.saves = 0;
    this.waiting = false;
  }

  edited(event) {
    const form = event.target.form;
    if (form?.dataset.controller?.includes("auto-submit-form"))
      this.edits.add(form);
  }

  saving({ target }) {
    if (this.#confirms(target)) return;

    this.edits.delete(target);
    this.saves += 1;
  }

  // A successful save also replaces the confirm button, which is when the page
  // shows its result (see confirmationTargetConnected).
  saved({ target, detail }) {
    if (this.#confirms(target) || detail.success) return;

    this.saves = Math.max(this.saves - 1, 0);
    this.waiting = false;
  }

  confirmationTargetConnected() {
    this.saves = Math.max(this.saves - 1, 0);
    if (!this.waiting || this.#busy()) return;

    this.waiting = false;
    const button = this.confirmationTarget.querySelector("button");
    if (!button.disabled) button.form.requestSubmit();
  }

  confirm(event) {
    if (!this.#busy()) return;

    event.preventDefault();
    this.waiting = true;
  }

  #busy() {
    // A save can replace the rows around it, together with their edits.
    const edits = [...this.edits].filter((form) => form.isConnected);
    return this.saves > 0 || edits.length > 0;
  }

  #confirms(form) {
    return this.confirmationTarget.contains(form);
  }
}
