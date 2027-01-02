import { Controller } from "@hotwired/stimulus";

// The two-date form behind the period menu's "Custom dates" row.
export default class extends Controller {
  static targets = ["dialog", "start", "end"];

  open(event) {
    event.preventDefault();
    this.dialogTarget.showModal();
  }

  // Before the submission replaces the frame, so Back does not bring back a
  // cached page with the dialog open.
  close() {
    this.dialogTarget.close();
  }

  // Each date bounds the other, so the browser refuses a range that ends
  // before it starts.
  limit() {
    this.endTarget.min = this.startTarget.value;
    this.startTarget.max = this.endTarget.value;
  }
}
