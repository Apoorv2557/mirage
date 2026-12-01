# MIRAGE Isolated Decoy Environment Container
# Small base image with standard recon/file tools, non-root user, no network.
FROM alpine:3.20

# Install standard Linux tools simulated attackers explore with
RUN apk add --no-cache \
    bash \
    coreutils \
    grep \
    sed \
    gawk \
    findutils \
    tree \
    file \
    tar \
    gzip \
    shadow \
    sudo

# Create non-root attacker user
RUN useradd -m -s /bin/bash attacker && \
    echo "attacker:attacker" | chpasswd && \
    mkdir -p /environment && \
    chown -R attacker:attacker /environment

# Create custom sudoers entry for simulated privilege escalation check
RUN echo "attacker ALL=(ALL) NOPASSWD: /usr/bin/cat /var/log/*" > /etc/sudoers.d/attacker && \
    chmod 0440 /etc/sudoers.d/attacker

USER attacker
WORKDIR /environment

ENTRYPOINT ["/bin/bash"]
