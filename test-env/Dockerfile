FROM debian:13

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8

# Минимальный набор «как после netinst»: systemd, sshd и python для Ansible.
# sudo, ufw, curl и прочее намеренно не ставим — их должен ставить плейбук.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      systemd \
      systemd-sysv \
      openssh-server \
      python3 \
      python3-apt \
      kmod \
      iproute2 \
 && rm -rf /var/lib/apt/lists/* \
 && rm -f /etc/ssh/ssh_host_* \
 && mkdir -p /run/sshd /etc/ssh/sshd_config.d /etc/ssh/host_keys \
 && ln -sf /lib/systemd/system/multi-user.target /etc/systemd/system/default.target \
 && ln -sf /dev/null /etc/systemd/system/getty@tty1.service \
 && ln -sf /lib/systemd/system/ssh.service /etc/systemd/system/multi-user.target.wants/ssh.service

COPY entrypoint.sh /usr/local/sbin/entrypoint.sh
RUN chmod 0755 /usr/local/sbin/entrypoint.sh

EXPOSE 22
STOPSIGNAL SIGRTMIN+3
ENTRYPOINT ["/usr/local/sbin/entrypoint.sh"]
CMD ["/sbin/init"]
