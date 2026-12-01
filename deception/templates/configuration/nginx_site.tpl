server {
    listen 443 ssl;
    server_name {{HOST}} {{DOMAIN}};

    ssl_certificate /etc/ssl/certs/{{DOMAIN}}.crt;
    ssl_certificate_key /etc/ssl/private/{{TOKEN}}.key;

    location /internal {
        auth_basic "Restricted Vault";
        auth_basic_user_file /etc/nginx/htpasswd_{{TOKEN}};
    }
}
