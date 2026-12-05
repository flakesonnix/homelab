"""Exercise the custom Firefox shell and native controls in a disposable profile."""

import json
import os
from pathlib import Path
import shutil
import sys
import tempfile

from selenium import webdriver
from selenium.webdriver.common.action_chains import ActionChains
from selenium.webdriver.firefox.options import Options
from selenium.webdriver.firefox.service import Service
from selenium.webdriver.support.ui import WebDriverWait
import tinycss2


chrome = Path(sys.argv[1]).read_text()
user_js = Path(sys.argv[2]).read_text()


def validate_css(source):
    rules = tinycss2.parse_stylesheet(source, skip_comments=True, skip_whitespace=True)
    for rule in rules:
        assert rule.type != "error", rule
        assert rule.type != "at-rule", "The theme must not import a replacement layout"
        if rule.type == "qualified-rule":
            declarations = tinycss2.parse_declaration_list(
                rule.content, skip_comments=True, skip_whitespace=True
            )
            assert all(item.type != "error" for item in declarations), declarations
            for item in declarations:
                assert item.name.startswith("--") or item.name in {
                    "background-color",
                    "border",
                    "border-color",
                    "border-radius",
                    "box-shadow",
                    "color",
                    "color-scheme",
                    "font-weight",
                    "margin",
                    "padding-block",
                    "padding-inline",
                }, f"Do not hide or reposition native controls: {item.name}"


validate_css(chrome)
assert "${" not in chrome


def rgb(hex_color):
    channels = [int(hex_color[i : i + 2], 16) for i in (1, 3, 5)]
    return f"rgb({', '.join(map(str, channels))})"


with tempfile.TemporaryDirectory() as temporary:
    profile = Path(temporary)
    (profile / "chrome").mkdir()
    (profile / "chrome/userChrome.css").write_text(chrome)
    prefs = {
        "browser.tabs.warnOnClose": False,
        "browser.urlbar.suggest.searches": False,
    }
    (profile / "user.js").write_text(
        user_js
        + "\n"
        + "".join(f"user_pref({json.dumps(k)}, {json.dumps(v)});\n" for k, v in prefs.items())
    )
    options = Options()
    options.binary_location = shutil.which(os.environ.get("FIREFOX_BINARY", "firefox"))
    options.add_argument("--headless")
    options.add_argument("--profile")
    options.add_argument(str(profile))
    service = Service(
        executable_path=shutil.which("geckodriver"),
        service_args=["--allow-system-access"],
        log_output=sys.stdout,
    )
    with webdriver.Firefox(options=options, service=service) as browser:
        def css_color(value):
            """Resolve expected color-mix values using the browser's CSS engine."""
            return browser.execute_script(
                """
                const swatch = document.createElementNS("http://www.w3.org/1999/xhtml", "span");
                swatch.style.color = arguments[0];
                document.documentElement.append(swatch);
                const color = getComputedStyle(swatch).color;
                swatch.remove();
                return color;
                """,
                value,
            )

        browser.set_window_size(1280, 900)
        browser.get(
            "data:text/html,<a id='link' href='https://example.org/'>Link preview test</a>"
        )
        ActionChains(browser).move_to_element(browser.find_element("id", "link")).perform()
        browser.set_context("chrome")
        browser.execute_async_script(
            """
            const done = arguments[arguments.length - 1];
            if (document.documentElement.hasAttribute("sessionrestored")) {
              done();
            } else {
              new MutationObserver((_, observer) => {
                if (document.documentElement.hasAttribute("sessionrestored")) {
                  observer.disconnect();
                  done();
                }
              }).observe(document.documentElement, { attributes: true });
            }
            """
        )
        # Native Firefox hides the preview while no link is being hovered.
        WebDriverWait(browser, 5).until(
            lambda driver: driver.execute_script(
                'return getComputedStyle(document.querySelector("#statuspanel")).display !== "none";'
            )
        )
        result = browser.execute_script(
            """
            const style = selector => getComputedStyle(document.querySelector(selector));
            const bounds = selector => {
              const { top, bottom, left, right, height } =
                document.querySelector(selector).getBoundingClientRect();
              return { top, bottom, left, right, height };
            };
            const visible = selector => {
              const element = document.querySelector(selector);
              if (!element) return false;
              const style = getComputedStyle(element);
              const rect = element.getBoundingClientRect();
              return style.display !== "none" && style.visibility === "visible" &&
                Number(style.opacity) > 0 && rect.width > 0 && rect.height > 0 &&
                rect.left >= 0 && rect.right <= window.innerWidth;
            };
            // data: pages lack security controls. Simulate a supported page's
            // DOM state, retaining native CSS and the active security UI.
            const securitySelector = Services.prefs.getBoolPref(
              "browser.urlbar.trustPanel.featureGate", false
            ) ? "#trust-icon-container" : "#tracking-protection-icon-container";
            const security = document.querySelector(securitySelector);
            const hidden = security.getAttribute("hidden");
            const wasChromeUI = security.classList.contains("chromeUI");
            const proxyStates = [...document.querySelectorAll(
              "#urlbar, #urlbar .urlbar-input-container"
            )].map(element => [element, element.getAttribute("pageproxystate")]);
            for (const [element] of proxyStates) element.setAttribute("pageproxystate", "valid");
            security.removeAttribute("hidden");
            security.classList.remove("chromeUI");
            const securityVisible = visible(securitySelector);
            if (hidden !== null) security.setAttribute("hidden", hidden);
            security.classList.toggle("chromeUI", wasChromeUI);
            for (const [element, state] of proxyStates) {
              if (state === null) element.removeAttribute("pageproxystate");
              else element.setAttribute("pageproxystate", state);
            }
            const privateIndicatorVisible = [...document.querySelectorAll(
              ".private-browsing-indicator-with-label, .private-browsing-indicator-button"
            )].some(indicator => {
              const style = getComputedStyle(indicator);
              const rect = indicator.getBoundingClientRect();
              return style.display !== "none" && style.visibility === "visible" &&
                rect.width > 0 && rect.height > 0;
            });
            const { PrivateBrowsingUtils } = ChromeUtils.importESModule(
              "resource://gre/modules/PrivateBrowsingUtils.sys.mjs"
            );
            return {
              privateMode: PrivateBrowsingUtils.isWindowPrivate(window),
              privateIndicatorVisible,
              tabs: bounds("#TabsToolbar"),
              nav: bounds("#nav-bar"),
              content: bounds("#browser"),
              viewport: window.innerHeight,
              width: window.innerWidth,
              background: style("body").backgroundColor,
              toolbar: style("#nav-bar").backgroundColor,
              selectedBackground: style(".tabbrowser-tab[selected] .tab-background").backgroundColor,
              selected: style(".tabbrowser-tab[selected] .tab-content").color,
              tabDecoration: getComputedStyle(
                document.querySelector(".tabbrowser-tab[selected] .tab-content"), "::before"
              ).content,
              security: securityVisible,
              status: style("#statuspanel").display,
              navOpacity: style("#nav-bar").opacity,
              navRadius: style("#nav-bar").borderTopLeftRadius,
              navBorder: style("#nav-bar").borderTopWidth,
              tabRadius: style(".tabbrowser-tab[selected] .tab-background").borderTopLeftRadius,
              tabShadow: style(".tabbrowser-tab[selected] .tab-background").boxShadow,
              tabWeight: style(".tabbrowser-tab[selected] .tab-label").fontWeight,
              urlbarRadius: style("#urlbar").getPropertyValue("--urlbar-border-radius").trim(),
              counter: style(".tabbrowser-tab").counterIncrement,
              buttons: Object.fromEntries([
                "#back-button", "#forward-button", "#reload-button",
                "#downloads-button", "#unified-extensions-button",
                "#PanelUI-menu-button", "#star-button-box",
                "#tabs-newtab-button", ".tabbrowser-tab[selected] .tab-close-button",
              ].map(selector => [selector, visible(selector)])),
            };
            """
        )
        print(json.dumps(result, indent=2))
        assert not result["privateMode"], result
        assert not result["privateIndicatorVisible"], result
        assert result["background"] == rgb(os.environ["expectedBackground"]), result
        assert result["toolbar"] == css_color(os.environ["expectedToolbar"]), result
        assert result["selectedBackground"] == css_color(os.environ["expectedSelected"]), result
        assert result["selected"] == rgb(os.environ["expectedText"]), result
        assert result["tabDecoration"] in ("none", "normal"), result
        assert "tab-counter" not in result["counter"], result
        assert result["security"], result
        assert result["status"] != "none", result
        assert result["navOpacity"] == "1", result
        assert result["navRadius"] == "16px", result
        assert result["navBorder"] == "1px", result
        assert result["tabRadius"] == "12px", result
        assert "inset" in result["tabShadow"], result
        assert result["tabWeight"] == "600", result
        assert result["urlbarRadius"] == "12px", result
        assert all(result["buttons"].values()), result
        assert result["nav"]["left"] >= 8, result
        assert result["nav"]["right"] <= result["width"] - 8, result
        assert result["tabs"]["height"] >= 36, result
        assert result["tabs"]["top"] >= 0, result
        assert result["tabs"]["bottom"] <= result["nav"]["top"] + 1, result
        assert result["nav"]["bottom"] <= result["content"]["top"] + 1, result
        assert abs(result["content"]["bottom"] - result["viewport"]) <= 1, result

        # A genuine private window must still show the privacy marker.
        private_window = browser.execute_async_script(
            """
            const done = arguments[arguments.length - 1];
            const { PrivateBrowsingUtils } = ChromeUtils.importESModule(
              "resource://gre/modules/PrivateBrowsingUtils.sys.mjs"
            );
            let privateWindow;
            const ready = subject => {
              if (subject !== privateWindow) return;
              Services.obs.removeObserver(ready, "browser-delayed-startup-finished");
              privateWindow.requestAnimationFrame(() => privateWindow.requestAnimationFrame(() => {
                const indicatorVisible = [...privateWindow.document.querySelectorAll(
                  ".private-browsing-indicator-with-label, .private-browsing-indicator-button"
                )].some(indicator => {
                  const style = privateWindow.getComputedStyle(indicator);
                  const rect = indicator.getBoundingClientRect();
                  return style.display !== "none" && style.visibility === "visible" &&
                    rect.width > 0 && rect.height > 0;
                });
                const result = {
                  privateMode: PrivateBrowsingUtils.isWindowPrivate(privateWindow),
                  indicatorVisible,
                };
                privateWindow.close();
                done(result);
              }));
            };
            Services.obs.addObserver(ready, "browser-delayed-startup-finished");
            privateWindow = OpenBrowserWindow({ private: true });
            """
        )
        print("private window:", json.dumps(private_window))
        assert private_window == {"privateMode": True, "indicatorVisible": True}, private_window

        # Native menus must still open through their visible toolbar buttons.
        browser.find_element("id", "PanelUI-menu-button").click()
        WebDriverWait(browser, 5).until(
            lambda driver: driver.execute_script(
                'return document.querySelector("#appMenu-popup").state === "open";'
            )
        )
        panel_shape = browser.execute_script(
            """
            return {
              radius: getComputedStyle(document.querySelector("#appMenu-popup"))
                .getPropertyValue("--panel-border-radius").trim(),
              transparency: matchMedia("(-moz-gtk-csd-transparency-available)").matches,
            };
            """
        )
        # Headless/no-alpha Linux deliberately retains Firefox's square fallback.
        assert panel_shape["radius"] == (
            "16px" if panel_shape["transparency"] else "0px"
        ), panel_shape
        browser.execute_script('document.querySelector("#appMenu-popup").hidePopup();')
        WebDriverWait(browser, 5).until(
            lambda driver: driver.execute_script(
                'return document.querySelector("#appMenu-popup").state === "closed";'
            )
        )

        # Ctrl+L keeps the already-visible native toolbar usable.
        focused = browser.execute_script(
            """
            gURLBar.focus();
            return getComputedStyle(document.querySelector("#nav-bar")).opacity;
            """
        )
        assert focused == "1", focused

        # Suggestions open below the native top toolbar, inside the viewport.
        browser.execute_script('gURLBar.search("https://example.org/firefox-theme-test");')
        WebDriverWait(browser, 10).until(
            lambda driver: driver.execute_script("return gURLBar.view.isOpen;")
        )
        suggestions = browser.execute_script(
            """
            const view = document.querySelector("#urlbar .urlbarView").getBoundingClientRect();
            const input = document.querySelector("#urlbar-input").getBoundingClientRect();
            return {
              top: view.top, bottom: view.bottom, height: view.height,
              inputCenter: input.top + input.height / 2,
              inputBottom: input.bottom, viewport: window.innerHeight,
              opacity: getComputedStyle(document.querySelector("#urlbar")).opacity,
            };
            """
        )
        print("suggestions:", json.dumps(suggestions))
        assert suggestions["opacity"] == "1", suggestions
        assert suggestions["height"] > 0, suggestions
        assert suggestions["top"] >= 0, suggestions
        # Native rounded popup padding can slightly overlap the input's edge.
        assert suggestions["top"] >= suggestions["inputCenter"], suggestions
        assert suggestions["bottom"] > suggestions["inputBottom"], suggestions
        assert suggestions["bottom"] <= suggestions["viewport"] + 1, suggestions

        # Insets must not push navigation controls out of a narrower window.
        browser.execute_script("gURLBar.view.close();")
        browser.set_window_size(820, 740)
        narrow = browser.execute_script(
            """
            return Object.fromEntries([
              "#back-button", "#forward-button", "#reload-button",
              "#PanelUI-menu-button", "#urlbar-input",
            ].map(selector => {
              const element = document.querySelector(selector);
              const style = getComputedStyle(element);
              const rect = element.getBoundingClientRect();
              return [selector, style.display !== "none" && style.visibility === "visible" &&
                rect.width > 0 && rect.left >= 0 && rect.right <= window.innerWidth];
            }));
            """
        )
        assert all(narrow.values()), narrow
        browser.set_window_size(1280, 900)

        # Leave F11's layout and keyboard navigation to Firefox.
        fullscreen_navigation = browser.execute_script(
            """
            gURLBar.view.close();
            gBrowser.selectedBrowser.focus();
            document.documentElement.setAttribute("inFullscreen", "true");
            gURLBar.focus();
            return {
              visibility: getComputedStyle(
                document.querySelector("#navigator-toolbox")
              ).visibility,
              opacity: getComputedStyle(document.querySelector("#nav-bar")).opacity,
              transform: getComputedStyle(
                document.querySelector("#navigator-toolbox")
              ).transform,
              navMargin: getComputedStyle(document.querySelector("#nav-bar")).marginLeft,
              navRadius: getComputedStyle(document.querySelector("#nav-bar")).borderTopLeftRadius,
            };
            """
        )
        assert fullscreen_navigation == {
            "visibility": "visible",
            "opacity": "1",
            "transform": "none",
            "navMargin": "0px",
            "navRadius": "0px",
        }, fullscreen_navigation

        # Native video fullscreen must not leave the old bottom-toolbar margin.
        fullscreen = browser.execute_script(
            """
            document.documentElement.setAttribute("inDOMFullscreen", "true");
            return {
              gap: getComputedStyle(document.querySelector("#browser")).marginBottom,
              position: getComputedStyle(document.querySelector("#navigator-toolbox")).position,
            };
            """
        )
        assert fullscreen["gap"] == "0px", fullscreen
        assert fullscreen["position"] != "fixed", fullscreen
