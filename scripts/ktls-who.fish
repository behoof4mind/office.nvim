#!/usr/bin/env fish

set CONTEXT oidc@dev-main
set NS kube-system
set POD ktls-who
set SCRIPT_DIR (dirname (status --current-filename))
set MANIFEST $SCRIPT_DIR/ktls-who-manifest.yaml
set OUTFILE /tmp/ktls-who.txt

echo "==> Deploying debug pod on $CONTEXT ..."
kubectl --context $CONTEXT apply -f $MANIFEST
or begin
    echo "ERROR: apply failed"
    exit 1
end

echo "==> Waiting for pod to complete (max 120s) ..."
set deadline (math (date +%s) + 120)
while true
    set phase (kubectl --context $CONTEXT -n $NS get pod $POD -o jsonpath='{.status.phase}' 2>/dev/null)
    echo "  phase=$phase"
    if test "$phase" = Succeeded; or test "$phase" = Failed
        break
    end
    if test (date +%s) -ge $deadline
        echo "  timeout"
        break
    end
    sleep 3
end

echo ""
echo "==> Collecting output into $OUTFILE ..."
kubectl --context $CONTEXT -n $NS logs $POD | tee $OUTFILE

echo ""
echo "==> Cleaning up ..."
kubectl --context $CONTEXT -n $NS delete pod $POD --wait=false

echo ""
echo "Results saved to $OUTFILE"
