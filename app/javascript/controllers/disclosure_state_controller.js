import { Controller } from "@hotwired/stimulus";

// Leaves every <details> inside this element open or closed, as the reader has
// it, when a page refresh morphs the page. The server always renders its own
// default. Give each <details> an id, so that a refresh which reorders them
// matches the right one.
// Action: turbo:before-morph-attribute->disclosure-state#keep
export default class extends Controller {
  keep(event) {
    if (event.detail.attributeName === "open") event.preventDefault();
  }
}
