<?php

use dokuwiki\Extension\AuthPlugin;

/**
 * Trust only identities supplied by mireo's LDAP-backed Caddy gateway.
 * The guest firewall independently restricts the HTTP backend to mireo.
 */
class auth_plugin_authgateway extends AuthPlugin
{
    public function __construct()
    {
        parent::__construct();
        $this->cando['external'] = true;
        $this->cando['logout'] = false; // Sessions are managed at /ldap/.
    }

    public function trustExternal($user, $pass, $sticky = false)
    {
        global $USERINFO;

        // Never reuse an earlier wiki session when gateway identity is absent.
        unset($_SERVER['REMOTE_USER'], $_SESSION[DOKU_COOKIE]['auth']);
        $USERINFO = [];
        if (!in_array($_SERVER['REMOTE_ADDR'] ?? '', ['10.8.0.1', 'fd00:cafe:1::1'], true)) {
            return false;
        }

        $user = trim($_SERVER['HTTP_REMOTE_USER'] ?? '');
        if ($user === '' || $user !== stripctl($user)) {
            return false;
        }

        $USERINFO = [
            'name' => $_SERVER['HTTP_REMOTE_NAME'] ?? $user,
            'mail' => $_SERVER['HTTP_REMOTE_EMAIL'] ?? '',
            'grps' => array_values(array_filter(array_map(
                'trim',
                explode(',', $_SERVER['HTTP_REMOTE_GROUPS'] ?? '')
            ))),
        ];
        $_SERVER['REMOTE_USER'] = $user;
        $_SESSION[DOKU_COOKIE]['auth'] = [
            'user' => $user,
            'pass' => '',
            'info' => $USERINFO,
        ];
        return true;
    }

    public function checkPass($user, $pass)
    {
        return false; // No local-password or HTTP Basic fallback.
    }

    public function getUserData($user, $requireGroups = true)
    {
        global $USERINFO;
        return $user === ($_SERVER['REMOTE_USER'] ?? null) ? $USERINFO : false;
    }
}
