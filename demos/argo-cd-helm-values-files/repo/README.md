# helm-values

Example repository for "Supplying Custom Values Files to Helm Charts in Argo CD".

- `multiple-source-application/`: Solution 1, values files for the multi-source Applications
- `apps/solution-2-*`: Solution 2, values inline in the Application manifests
- `helm-umbrella-chart/`: Solution 3, the umbrella chart and its values files
- `apps/`: the Argo CD Applications for each solution
- `kargo/`: Kargo Project, Warehouse and Stages
