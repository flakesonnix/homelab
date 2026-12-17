{
  lib,
  buildPythonPackage,
  fetchurl,
  setuptools,

  python-socketio,
  python-engineio,
  packaging,
  requests,
}:

# Maintained continuation of uptime-kuma-api (upstream last released 2023).
# Same import name (`uptime_kuma_api`) but native Uptime Kuma 2.x support:
# add_monitor sends `conditions`, save_status_page handles `incidents` and
# `analyticsType`. Replaces the in-script backports in uptime-kuma-sync.nix.
buildPythonPackage rec {
  pname = "uptime-kuma-api2";
  version = "2.11.2"; # supports Uptime Kuma 1.21.3 - 2.5.12

  pyproject = true;

  # Exact PyPI URL: fetchPypi's generic path 404s for this distribution
  # (sdist filename uses underscores, files.pythonhosted uses hashed dirs).
  src = fetchurl {
    url = "https://files.pythonhosted.org/packages/f6/59/028dfebc9048dd77100fb0618e0ca9cb97e1f7bc7dd8644c27a3021be4fd/uptime_kuma_api2-2.11.2.tar.gz";
    hash = "sha256-x+9yfcRPWx6wtaAExgi8YyaL45a10ScfQbIu7TEynD4=";
  };

  build-system = [ setuptools ];

  propagatedBuildInputs = [
    python-socketio
    python-engineio
    packaging
    requests
  ];

  pythonImportsCheck = [ "uptime_kuma_api" ];

  meta = with lib; {
    description = "Python wrapper for the Uptime Kuma Socket.IO API (v2 support)";
    homepage = "https://github.com/pbarone/uptime-kuma-api2";
    license = licenses.mit;
  };
}
