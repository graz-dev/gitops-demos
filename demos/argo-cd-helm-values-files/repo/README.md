# helm-values

Three ways to give the podinfo Helm chart per-environment values with Argo CD.

- `multiple-source-application/`: Solution 1, values files for multi-source Applications
- `apps/solution-2-*`: Solution 2, values inline in the Application manifests
- `helm-umbrella-chart/`: Solution 3, an umbrella chart and its values files
- `apps/`: the Argo CD Applications for each solution
- `kargo/`: Kargo Project, Warehouse and Stages
