#!/usr/bin/env fish

set SCRIPT_DIR (dirname (status --current-filename))
set MANIFEST $SCRIPT_DIR/ktls-check-manifest.yaml
set NS kube-system
set DS ktls-check
set OUTDIR /tmp/ktls-check
set SUMMARY $OUTDIR/summary.txt

mkdir -p $OUTDIR
echo "" > $SUMMARY

set CONTEXTS (kubectl config get-contexts -o name 2>/dev/null)

for CONTEXT in $CONTEXTS
    echo ""
    echo "========================================"
    echo "CLUSTER: $CONTEXT"
    echo "========================================"

    set OUTFILE $OUTDIR/$CONTEXT.txt

    # deploy
    kubectl --context $CONTEXT apply -f $MANIFEST 2>&1
    if test $status -ne 0
        echo "[$CONTEXT] ERROR: apply failed - skipping" | tee -a $SUMMARY
        continue
    end

    # wait up to 180s for non-pending pods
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

    # collect logs per pod with node name
    echo "# CLUSTER: $CONTEXT" > $OUTFILE
    echo "" >> $OUTFILE

    for pod in (kubectl --context $CONTEXT -n $NS get pods -l app=$DS --field-selector=status.phase=Running -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null)
        set node (kubectl --context $CONTEXT -n $NS get pod $pod -o jsonpath='{.spec.nodeName}' 2>/dev/null)
        echo "--- pod=$pod node=$node ---" >> $OUTFILE
        kubectl --context $CONTEXT -n $NS logs $pod 2>/dev/null >> $OUTFILE
        echo "" >> $OUTFILE
    end

    # pod→node table
    echo "--- pod/node table ---" >> $OUTFILE
    kubectl --context $CONTEXT -n $NS get pods -l app=$DS -o wide --no-headers 2>/dev/null >> $OUTFILE

    # summary line per cluster
    set loaded     (grep -c 'STATUS: kTLS LOADED' $OUTFILE 2>/dev/null; or echo 0)
    set not_loaded (grep -c 'STATUS: kTLS not loaded' $OUTFILE 2>/dev/null; or echo 0)
    set active_use (grep -v '155648 0' $OUTFILE | grep -c 'STATUS: kTLS LOADED' 2>/dev/null; or echo 0)
    echo "$CONTEXT  loaded=$loaded  not_loaded=$not_loaded  active_users=$active_use" | tee -a $SUMMARY

    # cleanup
    kubectl --context $CONTEXT -n $NS delete daemonset $DS --wait=false 2>/dev/null
    echo "  cleaned up"
end

echo ""
echo "========================================"
echo "SUMMARY:"
cat $SUMMARY
echo "========================================"
echo "Per-cluster files: $OUTDIR/<context>.txt"
