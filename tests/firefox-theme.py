"""Exercise the shipped wmfox/Cyberdeck chrome in a disposable Firefox profile."""

import json
import os
from pathlib import Path
import re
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
upstream_path = re.search(r'@import url\("file://([^"]+)"\);', chrome).group(1)
upstream = Path(upstream_path).read_text()


def validate_css(source):
    rules = tinycss2.parse_stylesheet(source, skip_comments=True, skip_whitespace=True)
    for rule in rules:
        assert rule.type != "error", rule
        if rule.type == "qualified-rule":
            declarations = tinycss2.parse_declaration_list(
                rule.content, skip_comments=True, skip_whitespace=True
            )
            assert all(item.type != "error" for item in declarations), declarations


validate_css(upstream)
validate_css(chrome)
assert "counter-increment: tab-counter" in upstream
assert "${" not in chrome
assert "IBM Plex Mono" not in chrome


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
              const { top, bottom, height } =
                document.querySelector(selector).getBoundingClientRect();
              return { top, bottom, height };
            };
            // data: pages have no tracking shield; simulate a supported page
            // without bypassing the stylesheet under test.
            const tracking = document.querySelector("#tracking-protection-icon-container");
            const wasHidden = tracking.hidden;
            tracking.hidden = false;
            const trackingDisplay = getComputedStyle(tracking).display;
            tracking.hidden = wasHidden;
            const indicator = document.querySelector(
              ".private-browsing-indicator-with-label, #private-browsing-indicator-with-label"
            );
            const indicatorStyle = getComputedStyle(indicator);
            const indicatorRect = indicator.getBoundingClientRect();
            const { PrivateBrowsingUtils } = ChromeUtils.importESModule(
              "resource://gre/modules/PrivateBrowsingUtils.sys.mjs"
            );
            return {
              privateMode: PrivateBrowsingUtils.isWindowPrivate(window),
              privateIndicatorVisible: indicatorStyle.display !== "none" &&
                indicatorStyle.visibility === "visible" &&
                indicatorRect.width > 0 && indicatorRect.height > 0,
              tabs: bounds("#TabsToolbar"),
              content: bounds("#browser"),
              viewport: window.innerHeight,
              font: style("#navigator-toolbox").fontFamily,
              background: style("#TabsToolbar").backgroundColor,
              selected: style(".tabbrowser-tab[selected] .tab-content").color,
              badge: getComputedStyle(
                document.querySelector(".tabbrowser-tab[selected] .tab-content"), "::before"
              ).backgroundImage,
              tracking: trackingDisplay,
              status: style("#statuspanel").display,
              nav: style("#nav-bar").opacity,
              counter: style(".tabbrowser-tab").counterIncrement,
            };
            """
        )
        print(json.dumps(result, indent=2))
        assert not result["privateMode"], result
        assert not result["privateIndicatorVisible"], result
        assert os.environ["expectedFont"] in result["font"], result
        assert result["background"] == rgb(os.environ["expectedBackground"]), result
        assert result["selected"] == rgb(os.environ["expectedText"]), result
        assert "linear-gradient" in result["badge"], result
        assert "tab-counter" in result["counter"], result
        assert result["tracking"] != "none", result
        assert result["status"] != "none", result
        assert result["nav"] == "0", result
        assert 26 <= result["tabs"]["height"] <= 30, result
        assert abs(result["tabs"]["bottom"] - result["viewport"]) <= 1, result
        assert result["content"]["bottom"] <= result["tabs"]["top"] + 1, result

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
                const indicator = privateWindow.document.querySelector(
                  ".private-browsing-indicator-with-label, #private-browsing-indicator-with-label"
                );
                const style = privateWindow.getComputedStyle(indicator);
                const rect = indicator.getBoundingClientRect();
                const result = {
                  privateMode: PrivateBrowsingUtils.isWindowPrivate(privateWindow),
                  indicatorVisible: style.display !== "none" &&
                    style.visibility === "visible" && rect.width > 0 && rect.height > 0,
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

        # Ctrl+L's underlying focus action must reveal the auto-hidden toolbar.
        focused = browser.execute_script(
            """
            gURLBar.focus();
            return getComputedStyle(document.querySelector("#nav-bar")).opacity;
            """
        )
        assert focused == "1", focused

        # Bottom chrome must open suggestions upward, not outside the window.
        browser.execute_script('gURLBar.search("https://example.org/wmfox-theme-test");')
        WebDriverWait(browser, 10).until(
            lambda driver: driver.execute_script("return gURLBar.view.isOpen;")
        )
        suggestions = browser.execute_script(
            """
            const view = document.querySelector("#urlbar .urlbarView").getBoundingClientRect();
            const input = document.querySelector("#urlbar-input").getBoundingClientRect();
            return {
              top: view.top, bottom: view.bottom, height: view.height,
              inputTop: input.top, viewport: window.innerHeight,
              opacity: getComputedStyle(document.querySelector("#urlbar")).opacity,
            };
            """
        )
        print("suggestions:", json.dumps(suggestions))
        assert suggestions["opacity"] == "1", suggestions
        assert suggestions["height"] > 0, suggestions
        assert suggestions["top"] >= 0, suggestions
        assert suggestions["bottom"] <= suggestions["inputTop"] + 1, suggestions

        # F11 must keep keyboard navigation usable even with auto-hidden chrome.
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
            };
            """
        )
        assert fullscreen_navigation == {
            "visibility": "visible",
            "opacity": "1",
            "transform": "none",
        }, fullscreen_navigation

        # Check video fullscreen without needing a window manager in the sandbox.
        fullscreen = browser.execute_script(
            """
            document.documentElement.setAttribute("inDOMFullscreen", "true");
            return {
              visibility: getComputedStyle(
                document.querySelector("#navigator-toolbox")
              ).visibility,
              gap: getComputedStyle(document.querySelector("#browser")).marginBottom,
            };
            """
        )
        assert fullscreen == {"visibility": "collapse", "gap": "0px"}, fullscreen
