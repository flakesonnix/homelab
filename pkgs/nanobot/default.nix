{
  lib,
  python3Packages,
  fetchPypi,
  fetchurl,
}:

# Not in nixpkgs (as of the pinned nixpkgs): build from the PyPI sdist,
# which ships the prebuilt WebUI assets (nanobot/web/dist) that a
# GitHub checkout lacks (git-ignored, built via bun upstream).
# oauth-cli-kit is the only dependency missing from nixpkgs.
let
  oauthCliKit = python3Packages.buildPythonPackage {
    pname = "oauth-cli-kit";
    version = "0.1.6";
    format = "pyproject";

    # fetchurl, not fetchPypi: the sdist file uses underscores
    # (oauth_cli_kit-...) where fetchPypi would build a hyphenated name.
    src = fetchurl {
      url = "https://files.pythonhosted.org/packages/7d/65/db8768844cff218ae2bb19305ec1abe95e414c9953af205fe1b75a5e2300/oauth_cli_kit-0.1.6.tar.gz";
      hash = "sha256-clL1fhovnbp6lIlMEbl5+DiEs8iK87T+AgY3CisSBJk=";
    };

    nativeBuildInputs = with python3Packages; [
      hatchling
      hatch-vcs
    ];

    propagatedBuildInputs = with python3Packages; [
      httpx
      platformdirs
    ];

    pythonImportsCheck = [ "oauth_cli_kit" ];
  };
in
python3Packages.buildPythonApplication {
  pname = "nanobot-ai";
  version = "0.5.1";
  format = "pyproject";

  # PyPI sdist (not GitHub): includes the built WebUI dist artifacts.
  # fetchurl for the same underscore-filename reason as oauth-cli-kit.
  src = fetchurl {
    url = "https://files.pythonhosted.org/packages/6e/5b/34fec1e6309915d6babf3e74ca8eeae1b4ad2a9198144aab71ece85c42d1/nanobot_ai-0.5.1.tar.gz";
    hash = "sha256-pAhnNACdf9+zuoOmJk6xwg+EXMM9MA/6v2V5FJRzNso=";
  };

  nativeBuildInputs = with python3Packages; [ hatchling ];

  # nixpkgs ships newer majors than nanobot 0.5.1 pins; relax instead of
  # vendoring older copies (runtime smoke-tested against these versions).
  pythonRelaxDeps = [
    "agent-client-protocol"
    "anthropic"
    "mcp"
    "pypdf"
    "rich"
    "sigstore"
    "websockets"
  ];

  propagatedBuildInputs =
    with python3Packages;
    [
      agent-client-protocol
      aiohttp
      anthropic
      croniter
      cryptography
      ddgs
      defusedxml
      dulwich
      filelock
      httpx
      pysocks # httpx[socks] extra
      jinja2
      json-repair
      jsonschema
      loguru
      lxml-html-clean
      markdown-it-py
      mcp
      openai
      openpyxl
      packaging
      pillow
      platformdirs
      prompt-toolkit
      pydantic
      pydantic-settings
      pypdf
      python-docx
      python-pptx
      pyyaml
      qrcode
      questionary
      rapidfuzz
      readability-lxml
      referencing
      regex
      rich
      setproctitle
      sigstore
      tiktoken
      typer
      tzdata
      tzlocal
      watchfiles
      websockets
      yarl
    ]
    ++ [ oauthCliKit ];

  pythonImportsCheck = [ "nanobot" ];

  meta = {
    description = "Lightweight personal AI assistant framework (OpenClaw-inspired)";
    homepage = "https://github.com/HKUDS/nanobot";
    license = lib.licenses.mit;
    mainProgram = "nanobot";
  };
}
