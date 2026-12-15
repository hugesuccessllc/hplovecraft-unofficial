// Light/dark toggle for the Lovecraft archive pages.
// By default the page follows the browser's colour setting, and keeps following it
// if that setting changes. The reader's own choice, made with the button, is stored in
// localStorage and overrides the browser setting from then on.
(function () {
  var KEY = "theme";
  var root = document.documentElement;
  var systemQuery = window.matchMedia ? window.matchMedia("(prefers-color-scheme: dark)") : null;

  // "dark" or "light" if the reader has chosen one, otherwise null.
  function savedChoice() {
    try {
      var value = localStorage.getItem(KEY);
      return value === "dark" || value === "light" ? value : null;
    } catch (e) {
      return null;
    }
  }

  // The theme the page is actually showing right now.
  function effectiveTheme() {
    return savedChoice() || (systemQuery && systemQuery.matches ? "dark" : "light");
  }

  // Set the attribute only for an explicit choice. With no choice the stylesheet's
  // prefers-color-scheme rules apply, so the page follows the browser.
  function applyChoice() {
    var choice = savedChoice();
    if (choice) {
      root.setAttribute("data-theme", choice);
    } else {
      root.removeAttribute("data-theme");
    }
    updateLabels();
  }

  function updateLabels() {
    var label = effectiveTheme() === "dark" ? "Switch to light mode" : "Switch to dark mode";
    var buttons = document.querySelectorAll("[data-theme-toggle]");
    for (var i = 0; i < buttons.length; i++) {
      buttons[i].textContent = label;
    }
  }

  function toggle() {
    var next = effectiveTheme() === "dark" ? "light" : "dark";
    try {
      localStorage.setItem(KEY, next);
    } catch (e) {
      // Storage may be blocked. The toggle still works for this page view.
    }
    applyChoice();
  }

  // Apply as soon as the script runs, so the page does not flash the wrong colours.
  applyChoice();

  document.addEventListener("DOMContentLoaded", function () {
    updateLabels();
    var buttons = document.querySelectorAll("[data-theme-toggle]");
    for (var i = 0; i < buttons.length; i++) {
      buttons[i].addEventListener("click", toggle);
    }
  });

  // If the browser's setting changes and the reader has not chosen, update the button label.
  // The colours already follow the setting through the stylesheet.
  if (systemQuery && systemQuery.addEventListener) {
    systemQuery.addEventListener("change", updateLabels);
  }
})();
