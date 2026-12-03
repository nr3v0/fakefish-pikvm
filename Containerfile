# FakeFish for PiKVM and BliKVM (kvmd API). Builds FROM the shared core
# (fakefish-ipmi: `make core`) and adds only the scripts: curl and jq are already in the core.
ARG CORE_IMAGE=localhost/fakefish-core:latest
FROM ${CORE_IMAGE}
USER 0
COPY pikvm_scripts/ /opt/fakefish/custom_scripts/
RUN chmod 755 /opt/fakefish/custom_scripts/*.sh && chown -R 1024 /opt/fakefish/custom_scripts
ENV FAKEFISH_SCRIPT_TIMEOUT=180
USER 1024
