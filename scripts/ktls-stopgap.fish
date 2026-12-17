#!/usr/bin/env fish

# Usage: ktls-stopgap.fish [context]
#   With context: apply stopgap on that cluster only.
#   Without context: apply stopgap across ALL kubectl contexts.

set SCRIPT_DIR (dirname (status --current-filename))
set MANIFEST $SCRIPT_DIR/ktls-stopgap-manifest.yaml
set NS kube-system
set DS ktls-stopgap
set OUTDIR /tmp/ktls-stopgap
set SUMMARY $OUTDIR/summary.txt

mkdir -p $OUTDIR
echo "" > $SUMMARY

if test (count $argv) -ge 1
    set CONTEXTS $argv[1]
else
    set CONTEXTS (kubectl config get-contexts -o name 2>/dev/null)
end

for CONTEXT in $CONTEXTS
    echo ""
    echo "========================================"
    echo "CLUSTER: $CONTEXT"
    echo "========================================"

    set OUTFILE $OUTDIR/$CONTEXT.txt

    echo "==> Deploying stopgap DaemonSet on $CONTEXT ..."
    kubectl --context $CONTEXT apply -f $MANIFEST 2>&1
    if test $status -ne 0
        echo "[$CONTEXT] ERROR: apply failed - skipping" | tee -a $SUMMARY
        continue
    end

    echo "==> Polling until all non-pending pods running (max 180s) ..."
    set deadline (math (date +%s) + 180)
    while true
        set total   (kubectl --context $CONTEXT -n $NS get pods -l app=$DS --no-headers 2>/dev/null | wc -l | string trim)
        set running (kubectl --context $CONTEXT -n $NS get pods -l app=$DS --field-selector=status.phase=Running --no-headers 2>/dev/null | wc -l | string trim)
        set pending (kubectl --context $CONTEXT -n $NS get pods -l app=$DS --field-selector=status.phase=Pending --no-headers 2>/dev/null | wc -l | string trim)
        set done    (math $total - $pending)
        echo "  $CONTEXT: total=$total running=$running pending=$pending"
        if test $running -eq $done; and test $running -gt 0
            break
        end
        if test (date +%s) -ge $deadline
            echo "  timeout - collecting from $running running pods"
            break
        end
        sleep 5
    end

    echo ""
    echo "==> Collecting results into $OUTFILE ..."
    echo "# STOPGAP RESULTS: $CONTEXT" > $OUTFILE
    echo "" >> $OUTFILE

    for pod in (kubectl --context $CONTEXT -n $NS get pods -l app=$DS --field-selector=status.phase=Running -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null)
        set node (kubectl --context $CONTEXT -n $NS get pod $pod -o jsonpath='{.spec.nodeName}' 2>/dev/null)
        echo "--- pod=$pod node=$node ---" | tee -a $OUTFILE
        kubectl --context $CONTEXT -n $NS logs $pod | tee -a $OUTFILE
        echo "" | tee -a $OUTFILE
    end

    set unloaded (grep -c 'STATUS: unloaded OK' $OUTFILE 2>/dev/null; or echo 0)
    set skipped  (grep -c 'STATUS: use count=' $OUTFILE 2>/dev/null; or echo 0)
    set absent   (grep -c 'STATUS: tls not loaded' $OUTFILE 2>/dev/null; or echo 0)
    echo "$CONTEXT  unloaded=$unloaded  skipped_active=$skipped  already_absent=$absent" | tee -a $SUMMARY

    echo ""
    echo "==> Cleaning up ..."
    kubectl --context $CONTEXT -n $NS delete daemonset $DS --wait=false

    echo "  Results: $OUTFILE"
end

echo ""
echo "========================================"
echo "SUMMARY:"
cat $SUMMARY
echo "========================================"
echo "Per-cluster files: $OUTDIR/<context>.txt"
echo ""
echo "IMPORTANT: verify no service issues after stopgap."
echo "Check: kubectl --context <ctx> get pods -A | grep -v Running | grep -v Completed"
