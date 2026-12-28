import { Controller } from "@hotwired/stimulus";

// The form that opens on a category's Budget figure. It loads into an open
// popover, so it arrives after the popover has its place and its focus.
export default class extends Controller {
  static targets = ["amount"];

  connect() {
    // The field can get its focus before or after this controller connects.
    if (document.activeElement === this.amountTarget) this.selectAmount();

    // The popover moves when the form gives it its full height. Only then is it
    // known if the save button is below the edge, as on a phone.
    this.frame = requestAnimationFrame(() => {
      this.frame = requestAnimationFrame(() => {
        this.element.scrollIntoView({ block: "nearest" });
      });
    });
  }

  disconnect() {
    cancelAnimationFrame(this.frame);
  }

  // A parent's popover sits in the summary of its group, where a click on plain
  // text would collapse the group.
  keepGroupOpen(event) {
    if (!event.target.closest("button, input, label")) event.preventDefault();
  }

  // Typing replaces the present amount instead of adding digits to it.
  selectAmount() {
    this.amountTarget.select();
  }
}
