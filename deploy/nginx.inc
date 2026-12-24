    # FUTSU monitor begin
    location = /monitor { return 301 /monitor/; }
    location ^~ /monitor/ {
        client_max_body_size 16k;
        proxy_pass http://127.0.0.1:8796;
        proxy_set_header Host $host;
        proxy_set_header Authorization $http_authorization;
        proxy_set_header Cookie "";
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_connect_timeout 3s;
        proxy_read_timeout 8s;
        proxy_cache off;
        add_header Cache-Control "no-store" always;
    }
    # FUTSU monitor end
