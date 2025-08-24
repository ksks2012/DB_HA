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
- **Connection**: md5 authentication for all connections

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

## Backup and Recovery

### Logical Backups

The operator can be configured to perform automatic logical backups to S3. To enable:

1. Create an S3 bucket and IAM credentials
2. Update the cluster configuration with backup settings
3. Apply the changes

### Point-in-Time Recovery

The cluster supports point-in-time recovery using WAL-E or WAL-G when configured with S3 storage.

## Troubleshooting

### Common Issues

1. **Pods not starting**: Check resource availability and storage class
2. **Connection issues**: Verify service names and network policies
3. **Replication lag**: Check network connectivity between nodes

### Useful Commands

```bash
# Check operator logs
kubectl logs -l name=postgres-operator

# Check cluster events
kubectl get events --field-selector involvedObject.name=ha-pg-cluster

# Check pod resources
kubectl top pods -l cluster-name=ha-pg-cluster

# Check persistent volumes
kubectl get pv,pvc -l cluster-name=ha-pg-cluster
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