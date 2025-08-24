#!/bin/bash
# PostgreSQL HA Cluster Failover Runbook

set -e  # Exit on any error

echo "=== PostgreSQL HA Cluster Failover Test ==="
echo "Timestamp: $(date)"
echo

echo "Step 1: Check initial cluster status"
echo "-----------------------------------"
kubectl exec ha-pg-cluster-0 -- patronictl list
echo

echo "Step 2: Check which pod is currently the leader"
echo "---------------------------------------------"
for i in 0 1 2; do
    echo "Checking ha-pg-cluster-$i:"
    kubectl exec ha-pg-cluster-$i -- patronictl list | grep Leader || true
done
echo

echo "Step 3: Test connection to master service before failover"
echo "--------------------------------------------------------"
# Get password from secret
PGPASSWORD=$(kubectl get secret appuser.ha-pg-cluster.credentials.postgresql.acid.zalan.do -o jsonpath='{.data.password}' | base64 --decode)
kubectl run test-connection-pre --image=postgres:15 --rm -i --restart=Never --env="PGPASSWORD=$PGPASSWORD" -- psql -h ha-pg-cluster -U appuser -d appdb -c "SELECT current_database(), inet_server_addr(), inet_server_port();" 2>/dev/null || echo "Connection failed - cluster may not be ready"
echo

echo "Step 4: Simulate failure by deleting the primary pod"
echo "--------------------------------------------------"
LEADER_POD=$(kubectl exec ha-pg-cluster-0 -- patronictl list | grep Leader | awk '{print $2}' | head -1)
echo "Current leader pod: $LEADER_POD"
echo "Deleting leader pod..."
kubectl delete pod $LEADER_POD --grace-period=0 --force
echo

echo "Step 5: Wait for failover to complete"
echo "------------------------------------"
echo "Waiting 45 seconds for failover..."
sleep 45
echo

echo "Step 6: Verify new leader election"
echo "---------------------------------"
# Try to connect to any available pod to check cluster status
for i in 1 2 0; do
    if kubectl exec ha-pg-cluster-$i -- patronictl list 2>/dev/null; then
        break
    fi
done
echo

echo "Step 7: Test connection to master service after failover"
echo "-------------------------------------------------------"
kubectl run test-connection-post --image=postgres:15 --rm -i --restart=Never --env="PGPASSWORD=$PGPASSWORD" -- psql -h ha-pg-cluster -U appuser -d appdb -c "SELECT current_database(), inet_server_addr(), inet_server_port();" 2>/dev/null || echo "Connection test failed"
echo

echo "Step 8: Check replication status"
echo "-------------------------------"
kubectl run test-replication --image=postgres:15 --rm -i --restart=Never -- psql -h ha-pg-cluster -U postgres -c "SELECT client_addr, state, sync_state FROM pg_stat_replication;" 2>/dev/null || echo "Replication check failed"
echo

echo "Step 9: Verify all pods are running"
echo "----------------------------------"
kubectl get pods -l cluster-name=ha-pg-cluster
echo

echo "=== Failover test completed ==="