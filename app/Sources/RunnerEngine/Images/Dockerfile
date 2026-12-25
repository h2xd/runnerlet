# Written by gh-runner for each image build. Edit the copy in the app source,
# not the one in the data folder. The app checks every build arg against a
# strict pattern before the build, because EXTRA_APT is expanded by the shell.
ARG BASE_IMAGE=ubuntu:24.04
FROM ${BASE_IMAGE}
ARG RUNNER_VERSION
ARG EXTRA_APT=""
USER root
RUN test -n "$RUNNER_VERSION" \
 && { command -v apt-get >/dev/null || { echo "This base image has no apt-get. Take one that is made from Debian or Ubuntu."; exit 1; }; } \
 && export DEBIAN_FRONTEND=noninteractive \
 && apt-get update && apt-get install -y --no-install-recommends curl ca-certificates git jq unzip $EXTRA_APT \
 && rm -rf /var/lib/apt/lists/* \
 && { id runner >/dev/null 2>&1 || useradd --create-home --shell /bin/bash runner; }
WORKDIR /home/runner/actions-runner
RUN curl -fsSL -o r.tgz "https://github.com/actions/runner/releases/download/v${RUNNER_VERSION}/actions-runner-linux-arm64-${RUNNER_VERSION}.tar.gz" \
 && tar xzf r.tgz && rm r.tgz && ./bin/installdependencies.sh && rm -rf /var/lib/apt/lists/* && chown -R runner: /home/runner
USER runner
ENV HOME=/home/runner
ENTRYPOINT ["/bin/sh","-c","exec ./run.sh --jitconfig \"$JIT\""]
