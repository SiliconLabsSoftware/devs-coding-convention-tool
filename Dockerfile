# Optional container image: the GitHub Action installs the tools natively by
# default (see install.sh). Use this image for local runs or with the action's
# use-docker input.
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive \
    CCT_INSTALL_DIR=/opt/devs-coding-convention-tool \
    XDG_CACHE_HOME=/tmp/.pre-commit-cache

# Same installer as the native runner setup
COPY install.sh /action/install.sh
RUN bash /action/install.sh && rm -rf /var/lib/apt/lists/*
ENV PATH=/opt/devs-coding-convention-tool/bin:$PATH

# Set up Action resources
WORKDIR /action
COPY .pre-commit-config.yaml /action/
COPY tools /action/tools
COPY handle_custom_inputs.py /action/handle_custom_inputs.py
COPY entrypoint.sh /entrypoint.sh

RUN chmod +x /entrypoint.sh /action/handle_custom_inputs.py

ENTRYPOINT ["/entrypoint.sh"]
