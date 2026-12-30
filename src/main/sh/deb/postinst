#!/bin/sh

# Executed by installer at install step end.
echo "### Post-Install"

DEPLOY_USER_NAME=deploy
SMI_PROVIDER=setmy.info
ln -f -s /opt/${SMI_PROVIDER}/etc/profile.d/setmy-info.sh /etc/profile.d/setmy-info.sh
if command -v systemctl >/dev/null 2>&1; then
    ln -f -s /opt/${SMI_PROVIDER}/etc/systemd/system/example.service /etc/systemd/system/example.service
    ln -f -s /opt/${SMI_PROVIDER}/etc/systemd/system/setmy-info-deploy.path /etc/systemd/system/setmy-info-deploy.path
    ln -f -s /opt/${SMI_PROVIDER}/etc/systemd/system/setmy-info-deploy.service /etc/systemd/system/setmy-info-deploy.service
    ln -f -s /opt/${SMI_PROVIDER}/etc/systemd/system/setmy-info-half-past.service /etc/systemd/system/setmy-info-half-past.service
    ln -f -s /opt/${SMI_PROVIDER}/etc/systemd/system/setmy-info-half-past.timer /etc/systemd/system/setmy-info-half-past.timer
    systemctl daemon-reload || true
    systemctl enable --now setmy-info-deploy.path || true
    systemctl enable --now setmy-info-half-past.timer || true
fi
ln -f -s /opt/${SMI_PROVIDER}/bin/smi-binary /opt/${SMI_PROVIDER}/bin/smi-test
ln -f -s /opt/${SMI_PROVIDER}/bin/smi-binary /opt/${SMI_PROVIDER}/bin/smi-stealer
ln -f -s /opt/${SMI_PROVIDER}/bin/smi-extract /opt/${SMI_PROVIDER}/bin/smi-xvzf
ln -f -s /opt/${SMI_PROVIDER}/bin/smi-extract /opt/${SMI_PROVIDER}/bin/smi-xvjf
ln -f -s /opt/${SMI_PROVIDER}/bin/smi-extract /opt/${SMI_PROVIDER}/bin/smi-xvJf
ln -f -s /opt/${SMI_PROVIDER}/bin/smi-extract /opt/${SMI_PROVIDER}/bin/smi-xvf
# The external system uploads a package as the deploy user and says what it wants by the
# directory it uploads into, draft or published, so both have to exist and be writable by that
# user when this package is installed. It cannot set an environment variable, which is why the
# directory is the only signal; smi-incoming-deploy turns it into SMI_STAGE for the scriptlets.
mkdir -p /var/opt/${SMI_PROVIDER}
mkdir -p /var/opt/${SMI_PROVIDER}/incoming
mkdir -p /var/opt/${SMI_PROVIDER}/incoming/draft
mkdir -p /var/opt/${SMI_PROVIDER}/failed
mkdir -p /var/opt/${SMI_PROVIDER}/failed/draft
chown ${DEPLOY_USER_NAME}:${DEPLOY_USER_NAME} /var/opt/${SMI_PROVIDER}/incoming /var/opt/${SMI_PROVIDER}/incoming/draft
chmod 0755 /var/opt/${SMI_PROVIDER}/incoming /var/opt/${SMI_PROVIDER}/incoming/draft
# TODO(SMI-K8S-NODE-SETUP): this jobs directory block is a candidate to move out of the install
# scripts into a command smi-k8s-node-setup, run by hand once on each Kubernetes node only, as the
# package is installed everywhere (VMs of any provider, Docker images) where the jobs directory and
# its SELinux rule are not used. Steps for it: make $(smi-k8s-volume-location) with mode 1777; on
# SELinux add the container_file_t rule with semanage fcontext, of the path itself or, where the
# policy makes /var/opt an equivalent of /opt, of the /opt equivalent; restorecon -R it; without
# semanage chcon -R -t container_file_t; and fail loudly instead of the quiet || true here, so a
# label that did not take is seen. The same for the software share $(smi-var-location)/software,
# with mode 0755 and container_ro_file_t. Then drop this block from post.install.sh and postinst, keep
# check-files.sh in step, and document it in smi-k8s-node-setup(1) and smi-k8s-job-apply(1).
# Job directories of smi-k8s-job-apply, mounted from the host into containers, so on SELinux they
# need the container_file_t type a container may write; restorecon below applies the rule.
JOBS_DIR=/var/opt/${SMI_PROVIDER}/jobs
mkdir -p "${JOBS_DIR}"
chmod 1777 "${JOBS_DIR}"
# The share of software installed in advance, mounted read-only into the job containers at
# /opt/setmy.info/alternative, so on SELinux it needs the container_ro_file_t type. Its opt directory is
# where SMI_OPT_DIR=/var/opt/setmy.info/software/opt smi-install-package installs.
SOFTWARE_DIR=/var/opt/${SMI_PROVIDER}/software
mkdir -p "${SOFTWARE_DIR}/opt"
chmod 0755 "${SOFTWARE_DIR}" "${SOFTWARE_DIR}/opt"
# EL policies make /var/opt an equivalent of /opt and refuse a rule of /var/opt, so the /opt one is
# tried after it; that one labels /var/opt/setmy.info/jobs as well.
if command -v semanage >/dev/null 2>&1; then
    for FILE_SPEC in "${JOBS_DIR}" "${JOBS_DIR#/var}"; do
        semanage fcontext -a -t container_file_t "${FILE_SPEC}(/.*)?" 2>/dev/null \
            || semanage fcontext -m -t container_file_t "${FILE_SPEC}(/.*)?" 2>/dev/null && break
    done
    for FILE_SPEC in "${SOFTWARE_DIR}" "${SOFTWARE_DIR#/var}"; do
        semanage fcontext -a -t container_ro_file_t "${FILE_SPEC}(/.*)?" 2>/dev/null \
            || semanage fcontext -m -t container_ro_file_t "${FILE_SPEC}(/.*)?" 2>/dev/null && break
    done
fi
if command -v restorecon >/dev/null 2>&1; then
    restorecon -R /var/opt/${SMI_PROVIDER} || true
fi
if ! command -v semanage >/dev/null 2>&1 && command -v chcon >/dev/null 2>&1; then
    chcon -R -t container_file_t "${JOBS_DIR}" 2>/dev/null || true
    chcon -R -t container_ro_file_t "${SOFTWARE_DIR}" 2>/dev/null || true
fi

exit ${?}
