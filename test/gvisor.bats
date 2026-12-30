#!/usr/bin/env bats
# vim: set syntax=sh:

# Smoke tests for gVisor (containerd-shim-runsc-v1) exercising CRI-O's
# runtime_type = "vm" shimv2 code path.

load helpers

function setup() {
	setup_test
}

function teardown() {
	cleanup_test
}

function skip_unless_gvisor() {
	if [[ $RUNTIME_TYPE != vm || $CONTAINER_DEFAULT_RUNTIME != containerd-shim-runsc-v1 ]]; then
		skip "not running with gvisor"
	fi
}

# bats test_tags=crio:serial
@test "pod run with gvisor should have containerd-shim-runsc-v1 process running" {
	skip_unless_gvisor
	start_crio

	# Verify no gVisor shim process is running before starting a pod
	output="$(pgrep -fc '(^|/)[c]ontainerd-shim-runsc-v1([[:space:]]|$)' || true)"
	echo "$output"
	[[ "$output" == "0" ]]

	pod_id=$(crictl runp "$TESTDATA"/sandbox_config.json)

	# Verify the gVisor shim process is running for the pod
	output="$(pgrep -fc '(^|/)[c]ontainerd-shim-runsc-v1([[:space:]]|$)' || true)"
	echo "$output"
	[[ "$output" == "1" ]]

	crictl stopp "$pod_id"
	crictl rmp "$pod_id"

	# Verify the gVisor shim process exits after the pod is removed
	output="$(pgrep -fc '(^|/)[c]ontainerd-shim-runsc-v1([[:space:]]|$)' || true)"
	echo "$output"
	[[ "$output" == "0" ]]
}

@test "container run with gvisor runs inside gvisor sentry" {
	skip_unless_gvisor
	start_crio

	pod_id=$(crictl runp "$TESTDATA"/sandbox_config.json)
	ctr_id=$(crictl create "$pod_id" "$TESTDATA"/container_sleep.json "$TESTDATA"/sandbox_config.json)
	crictl start "$ctr_id"

	# gVisor emulates dmesg and prints its own Sentry startup banner
	output=$(crictl exec --sync "$ctr_id" dmesg)
	echo "$output"
	[[ "$output" == *"Starting gVisor"* ]]
}

@test "exec into a gvisor container" {
	skip_unless_gvisor
	start_crio

	pod_id=$(crictl runp "$TESTDATA"/sandbox_config.json)
	ctr_id=$(crictl create "$pod_id" "$TESTDATA"/container_sleep.json "$TESTDATA"/sandbox_config.json)
	crictl start "$ctr_id"

	output=$(crictl exec --sync "$ctr_id" echo hello-gvisor)
	echo "$output"
	[[ "$output" == *"hello-gvisor"* ]]

	crictl exec "$ctr_id" true
}

@test "gvisor container stop and remove lifecycle" {
	skip_unless_gvisor
	start_crio

	pod_id=$(crictl runp "$TESTDATA"/sandbox_config.json)
	ctr_id=$(crictl create "$pod_id" "$TESTDATA"/container_sleep.json "$TESTDATA"/sandbox_config.json)
	crictl start "$ctr_id"

	output=$(crictl inspect -o table "$ctr_id")
	[[ "$output" == *"CONTAINER_RUNNING"* ]]

	crictl stop "$ctr_id"

	output=$(crictl inspect -o table "$ctr_id")
	[[ "$output" == *"CONTAINER_EXITED"* ]]

	crictl rm "$ctr_id"
	crictl stopp "$pod_id"
	crictl rmp "$pod_id"

	output=$(crictl ps -a --quiet)
	[[ -z "$output" ]]

	output=$(crictl pods --quiet)
	[[ -z "$output" ]]
}

@test "gvisor short-lived container reports exit code 0" {
	skip_unless_gvisor
	start_crio

	pod_id=$(crictl runp "$TESTDATA"/sandbox_config.json)

	jq '.command = ["/bin/sh", "-c", "exit 0"] | .args = []' \
		"$TESTDATA"/container_sleep.json > "$TESTDIR/container_exit.json"

	ctr_id=$(crictl create "$pod_id" "$TESTDIR/container_exit.json" "$TESTDATA"/sandbox_config.json)
	crictl start "$ctr_id"

	EXPECTED_EXIT_STATUS=0 wait_until_exit "$ctr_id"

	output=$(crictl inspect -o table "$ctr_id")
	[[ "$output" == *"CONTAINER_EXITED"* ]]
	[[ "$output" == *"Exit Code: 0"* ]]
}

@test "crictl stats with gvisor should succeed" {
	skip_unless_gvisor
	start_crio

	pod_id=$(crictl runp "$TESTDATA"/sandbox_config.json)
	ctr_id=$(crictl create "$pod_id" "$TESTDATA"/container_sleep.json "$TESTDATA"/sandbox_config.json)
	crictl start "$ctr_id"

	output=$(crictl stats -o json)
	jq -e '.stats[0].attributes.id == "'"$ctr_id"'"' <<< "$output"

	output=$(crictl statsp --id "$pod_id" -o json)
	jq -e '.stats[0].attributes.id == "'"$pod_id"'"' <<< "$output"

	# Verify CRI-O is still serving after stats calls
	crictl version > /dev/null
}
