# PostgreSQL High Availability Cluster

This repository contains the configuration for deploying a highly available PostgreSQL cluster using the Zalando Postgres Operator on Kubernetes.

## Overview

The setup creates a 3-node PostgreSQL cluster with automatic failover capabilities, providing:
- **High Availability**: Automatic failover using Patroni
- **Load Balancing**: Separate services for master (write) and replica (read) operations
- **Scalability**: Easy scaling of replica instances
- **Backup & Recovery**: Built-in logical backup capabilities

## Architecture

```
┌─────────────────┐    ┌─────────────────┐    ┌─────────────────┐
│  ha-pg-cluster-0│    │  ha-pg-cluster-1│    │  ha-pg-cluster-2│
│    (Primary)    │    │   (Replica)     │    │   (Replica)     │
│                 │    │                 │    │                 │
│   PostgreSQL    │◄──►│   PostgreSQL    │◄──►│   PostgreSQL    │
│   + Patroni     │    │   + Patroni     │    │   + Patroni     │
└─────────────────┘    └─────────────────┘    └─────────────────┘
         │                       │                       │
         └───────────────────────┼───────────────────────┘
                                 │
                 ┌───────────────▼───────────────┐
                 │         Services              │
                 │                               │
                 │  ha-pg-cluster (Master)       │
                 │  ha-pg-cluster-repl (Replica) │
                 └───────────────────────────────┘
```

## Prerequisites

- Kubernetes cluster (v1.19+)
- kubectl configured to access your cluster
- Sufficient resources for 3 PostgreSQL instances

## Deployment

### 1. Install Zalando Postgres Operator

```bash
# Install the PostgreSQL CRD
kubectl apply -f https://raw.githubusercontent.com/zalando/postgres-operator/master/manifests/postgresql.crd.yaml

# Install RBAC configuration
kubectl apply -f https://raw.githubusercontent.com/zalando/postgres-operator/master/manifests/operator-service-account-rbac.yaml

# Install operator configuration
kubectl apply -f https://raw.githubusercontent.com/zalando/postgres-operator/master/manifests/configmap.yaml

# Deploy the operator
kubectl apply -f https://raw.githubusercontent.com/zalando/postgres-operator/master/manifests/postgres-operator.yaml
```

### 2. Verify Operator Installation

```bash
# Check if the operator is running
kubectl get pods -l name=postgres-operator

# Verify CRD installation
kubectl get crd postgresqls.acid.zalan.do
```

### 3. Deploy PostgreSQL Cluster

```bash
# Apply the cluster configuration
kubectl apply -f cluster.yaml
```

### 4. Verify Cluster Deployment

```bash
# Check cluster status
kubectl get postgresql

# Check pods
kubectl get pods -l cluster-name=ha-pg-cluster

# Check services
kubectl get svc -l cluster-name=ha-pg-cluster
```

## Cluster Configuration

The cluster is configured with the following specifications:

- **Team ID**: ha-team
- **PostgreSQL Version**: 15
- **Number of Instances**: 3 (1 master + 2 replicas)
- **Storage**: 10Gi per instance
- **Database**: appdb
- **User**: appuser (with superuser privileges)
- **Encoding**: UTF8
- **Data Checksums**: Enabled for data integrity
- **Socket Directory**: `/var/run/postgresql` for local connections
- **Authentication**: 
  - Local connections: trust (for Patroni)
  - Network connections: md5
  - Replication connections: md5

### Updated pg_hba Configuration

The cluster uses a secure pg_hba configuration:
```
- local all all trust                    # Local socket connections
- host all all 0.0.0.0/0 md5            # IPv4 network connections  
- host all all ::/0 md5                  # IPv6 network connections
- host replication standby 0.0.0.0/0 md5 # IPv4 replication
- host replication standby ::/0 md5      # IPv6 replication
```

## Services

The deployment creates the following services:

| Service Name | Type | Purpose | Port |
|--------------|------|---------|------|
| `ha-pg-cluster` | ClusterIP | Master (Write operations) | 5432 |
| `ha-pg-cluster-repl` | ClusterIP | Replicas (Read operations) | 5432 |
| `ha-pg-cluster-config` | ClusterIP | Internal configuration | N/A |

## Connection Information

### Master Connection (Write Operations)
```bash
Host: ha-pg-cluster.default.svc.cluster.local
Port: 5432
Database: appdb
Username: appuser
```

### Replica Connection (Read Operations)
```bash
Host: ha-pg-cluster-repl.default.svc.cluster.local
Port: 5432
Database: appdb
Username: appuser
```

## Getting Credentials

The operator automatically generates passwords and stores them in Kubernetes secrets:

```bash
# Get the password for appuser
kubectl get secret appuser.ha-pg-cluster.credentials.postgresql.acid.zalan.do -o jsonpath='{.data.password}' | base64 --decode

# Get the password for postgres user
kubectl get secret postgres.ha-pg-cluster.credentials.postgresql.acid.zalan.do -o jsonpath='{.data.password}' | base64 --decode
```

## Common Operations

### Connecting to the Database

#### From within the cluster:
```bash
# Connect to master (for writes)
kubectl run -it --rm psql --image=postgres:15 --restart=Never -- psql -h ha-pg-cluster -U appuser -d appdb

# Connect to replica (for reads)
kubectl run -it --rm psql --image=postgres:15 --restart=Never -- psql -h ha-pg-cluster-repl -U appuser -d appdb
```

#### Port forwarding for external access:
```bash
# Forward master port
kubectl port-forward svc/ha-pg-cluster 5432:5432

# Forward replica port
kubectl port-forward svc/ha-pg-cluster-repl 5433:5432
```

### Scaling the Cluster

To add more replicas, edit the cluster configuration:

```bash
kubectl patch postgresql ha-pg-cluster --type='merge' -p='{"spec":{"numberOfInstances":5}}'
```

### Checking Cluster Health

```bash
# Check overall cluster status
kubectl describe postgresql ha-pg-cluster

# Check individual pod logs
kubectl logs ha-pg-cluster-0

# Check Patroni cluster status
kubectl exec ha-pg-cluster-0 -- patronictl list
```

### Monitoring Replication

```bash
# Check replication status from master
kubectl exec ha-pg-cluster-0 -- psql -U postgres -c "SELECT * FROM pg_stat_replication;"

# Check replica lag
kubectl exec ha-pg-cluster-1 -- psql -U postgres -c "SELECT EXTRACT(EPOCH FROM (now() - pg_last_xact_replay_timestamp())) AS lag_seconds;"
```

## Failover Testing

### Automated Failover Runbook

The repository includes a comprehensive failover testing script (`failover-runbook.sh`) that:

1. **Checks initial cluster status** - Verifies all nodes are healthy
2. **Identifies current leader** - Determines which pod is the primary
3. **Tests connectivity** - Ensures applications can connect before failover
4. **Simulates failure** - Gracefully deletes the leader pod
5. **Monitors failover** - Waits for automatic leader election
6. **Verifies recovery** - Confirms new leader is elected and accessible
7. **Tests replication** - Checks that streaming replication is working
8. **Validates cluster health** - Ensures all pods are running

### Running the Failover Test

```bash
# Make the script executable
chmod +x failover-runbook.sh

# Run the failover test
./failover-runbook.sh
```

### Expected Failover Behavior

- **Detection Time**: ~5-10 seconds to detect leader failure
- **Election Time**: ~15-30 seconds for new leader election
- **Total Downtime**: Typically <45 seconds for automatic failover
- **Data Loss**: Zero data loss (synchronous replication by default)

## Backup and Recovery

### Logical Backups

The operator can be configured to perform automatic logical backups to S3. To enable:

1. Create an S3 bucket and IAM credentials
2. Update the cluster configuration with backup settings
3. Apply the changes

### Point-in-Time Recovery

The cluster supports point-in-time recovery using WAL-E or WAL-G when configured with S3 storage.

## Troubleshooting

## Troubleshooting

### Common Issues

1. **Cluster initialization failures**
   - **Symptoms**: Pods in `CrashLoopBackOff` state, "Failed to bootstrap cluster" errors
   - **Cause**: Incorrect pg_hba.conf configuration preventing local connections
   - **Solution**: Ensure `local all all trust` is included in pg_hba configuration

2. **Connection refused errors**
   - **Symptoms**: Applications cannot connect to database
   - **Cause**: Service not ready or incorrect connection parameters
   - **Solution**: Check service endpoints and ensure pods are in Running state

3. **Replication lag issues**
   - **Symptoms**: High lag values in `patronictl list` output
   - **Cause**: Network connectivity or resource constraints
   - **Solution**: Check network policies and resource allocation

4. **Split-brain scenarios**
   - **Symptoms**: Multiple leaders or no leader elected
   - **Cause**: Network partitions or DCS connectivity issues
   - **Solution**: Check Kubernetes API connectivity and restart affected pods

### Diagnostic Commands

```bash
# Check overall cluster status
kubectl get postgresql ha-pg-cluster

# Check individual pod logs
kubectl logs ha-pg-cluster-0

# Check Patroni cluster status from any pod
kubectl exec ha-pg-cluster-0 -- patronictl list

# Check replication status
kubectl exec ha-pg-cluster-0 -- psql -U postgres -c "SELECT * FROM pg_stat_replication;"

# Check if services are responding
kubectl run debug-pod --image=postgres:15 --rm -i --restart=Never -- psql -h ha-pg-cluster -U appuser -d appdb -c "SELECT version();"

# Monitor cluster events
kubectl get events --field-selector involvedObject.name=ha-pg-cluster --sort-by='.lastTimestamp'
```

### Performance Monitoring

```bash
# Check pod resources
kubectl top pods -l cluster-name=ha-pg-cluster

# Check persistent volumes
kubectl get pv,pvc -l cluster-name=ha-pg-cluster

# Monitor replication lag
kubectl exec ha-pg-cluster-1 -- psql -U postgres -c "SELECT EXTRACT(EPOCH FROM (now() - pg_last_xact_replay_timestamp())) AS lag_seconds;"
```

### Emergency Procedures

#### Manual Failover
```bash
# Force failover to specific node
kubectl exec ha-pg-cluster-1 -- patronictl failover --candidate ha-pg-cluster-1 --force

# Restart specific node
kubectl exec ha-pg-cluster-0 -- patronictl restart ha-pg-cluster-0 --force
```

#### Cluster Recovery
```bash
# If cluster is completely down, reinitialize from backup
kubectl exec ha-pg-cluster-0 -- patronictl reinit ha-pg-cluster-0 --force
```

## Complete Cluster Rebuild

If you need to completely delete and recreate the cluster (e.g., for testing or after major configuration changes):

### Step 1: Delete All Resources
```bash
# Delete the PostgreSQL cluster
kubectl delete postgresql ha-pg-cluster

# Force delete pods if they're stuck
kubectl delete pods -l cluster-name=ha-pg-cluster --force --grace-period=0

# Delete persistent volume claims (WARNING: This will delete all data)
kubectl delete pvc pgdata-ha-pg-cluster-0 pgdata-ha-pg-cluster-1 pgdata-ha-pg-cluster-2

# Delete services
kubectl delete services -l cluster-name=ha-pg-cluster

# Delete secrets
kubectl delete secrets -l cluster-name=ha-pg-cluster
```

### Step 2: Verify Clean State
```bash
# Ensure no resources remain
kubectl get pods,pvc,svc,secrets -l cluster-name=ha-pg-cluster
```

### Step 3: Recreate Cluster
```bash
# Apply the configuration
kubectl apply -f cluster.yaml

# Monitor the recreation process
kubectl get pods -l cluster-name=ha-pg-cluster -w
```

### Step 4: Verify Cluster Health
```bash
# Check cluster status (wait for all replicas to be streaming)
kubectl exec ha-pg-cluster-0 -- patronictl list

# Test connectivity
kubectl run test-connection --image=postgres:15 --rm -i --restart=Never -- psql -h ha-pg-cluster -U appuser -d appdb -c "SELECT version();"
```

## Security Considerations

- **Network Policies**: Consider implementing network policies to restrict access
- **TLS Encryption**: Enable TLS for encrypted connections
- **Secret Management**: Use external secret management systems for production
- **User Privileges**: Follow principle of least privilege for database users

## Maintenance

### Regular Tasks

1. Monitor disk usage and scale storage as needed
2. Review and rotate database passwords
3. Update PostgreSQL versions through operator upgrades
4. Monitor backup success and test recovery procedures

### Upgrading PostgreSQL

The operator supports in-place PostgreSQL upgrades. Update the version in the cluster specification and apply:

```yaml
spec:
  postgresql:
    version: "16"
```

## Configuration Reference

For detailed configuration options, refer to:
- [Zalando Postgres Operator Documentation](https://postgres-operator.readthedocs.io/)
- [PostgreSQL Configuration](https://www.postgresql.org/docs/current/runtime-config.html)
- [Patroni Configuration](https://patroni.readthedocs.io/en/latest/SETTINGS.html)

## Support

For issues and questions:
- Check the [Zalando Postgres Operator Issues](https://github.com/zalando/postgres-operator/issues)
- Review PostgreSQL logs and Patroni status
- Consult the official documentation