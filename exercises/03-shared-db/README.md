# Exercise 03 - A shared database

In the previous exercise, we have been running the whole solution together. So locally we already have a shared database in memory.
Let's now also create a module for deploying the combined database artifacts to a persistent database.

> Continue inside the `solution` folder. If you have a running application, you can stop it.

👉 Add a `shared-db` module

```sh
cds init shared-db --nodejs --add hana
```

Again, this is located parallel to our other projects and registered as npm workspace due to our wildcard configuration.

```
solution
├── feedback
├── incidents
├── node_modules
├── shared-db
├── srv
├── package-lock.json
└── package.json
```

You may also notice the `srv` folder that we created in the previous exercise. This is not considered as a workspace, because it does not have a `package.json`.

👉 Install node modules
```sh
npm i
```

👉 Add our application modules as dependencies
```sh
npm add --workspace shared-db @capire/incidents
npm add --workspace shared-db feedback
```

These now appear in the `shared-db/package.json`.

👉 Add a `shared-db/db/schema.cds`

```cds
using from '@capire/incidents';
using from 'feedback';
```

You may notice that this is exactly the same as we've done for running the solution together locally.
It combines the cds models of both incidents and feedback. In this case not for the services, but for the database artifacts.

If we want tighter control over what we use, we could also import from a specific directory like `@capire/incidents/db` (provided there is an `index.cds` in there) or from a specific file like `@capire/incidents/db/schema`.
There are scenarios though where the features defined in `srv` can modify what is needed on persistence level. A prominent example of this is the `@odata.draft.enabled` annotation. This is why by default both the `db` and `srv` folder are considered during `cds build --for hana`.

👉 Try it out
```sh
cds compile shared-db/db -2 hana
```

This compiles the cds model we just defined into ddl statements which can be used to initialize a HANA database with corresponding tables.
The tables should include our model from both incidents and feedback.

```sql
...
----- sap.capire.incidents.Incidents.hdbtable -----
COLUMN TABLE sap_capire_incidents_Incidents (
  ID NVARCHAR(36) NOT NULL,
  createdAt TIMESTAMP,
  createdBy NVARCHAR(255),
  modifiedAt TIMESTAMP,
  modifiedBy NVARCHAR(255),
  customer_ID NVARCHAR(5000),
  title NVARCHAR(5000),
  urgency_code NVARCHAR(5000) DEFAULT 'M',
  status_code NVARCHAR(5000) DEFAULT 'N',
  PRIMARY KEY(ID)
)
...
----- solution.feedback.Feedback.hdbtable -----
COLUMN TABLE solution_feedback_Feedback (
  ID NVARCHAR(36) NOT NULL,
  createdAt TIMESTAMP,
  createdBy NVARCHAR(255),
  modifiedAt TIMESTAMP,
  modifiedBy NVARCHAR(255),
  subject NVARCHAR(36) NOT NULL,
  "USER" NVARCHAR(255),
  responsiveness INTEGER,
  quality INTEGER,
  helpfulness INTEGER,
  comment NVARCHAR(200),
  PRIMARY KEY(ID),
  CONSTRAINT solution_feedback_Feedback_userSubject UNIQUE ("USER", subject)
)
...
```

## Security trade-offs & database isolation

Sharing a single SAP HANA HDI container across multiple microservices simplifies workshop setup and enables cross-module SQL joins, but it carries an important **data-isolation security trade-off**:

- Every microservice bound to the same HDI container receives the container's runtime technical user (`#OO` / `RT`), which has **full SQL-level read and write privileges on all tables in the schema** — including tables owned by other microservices (for example, `feedback-srv` can query or modify `sap_capire_incidents_Customers` including personal/credit-card fields, bypassing CAP's `@requires` and `@restrict` checks if `feedback-srv` is ever compromised).
- Schema changes deployed by one team can inadvertently break another microservice.

### Production hardening patterns

For production deployments where microservices have distinct trust boundaries or handle sensitive/personal data, apply least-privilege database isolation:

1. **Dedicated HDI containers per microservice (recommended):** Give `incidents-srv` and `feedback-srv` separate `hdi-shared` service instances so each service can only access its own tables. Expose read-only cross-service data either over authenticated service APIs (OData/REST or asynchronous events) or via an explicit **cross-container read-only `.hdbrole` + `.hdbgrants` + `.hdbsynonym`** that exposes only the minimum required columns (for example, `ID` and `title` of `Incidents`, never `Customers`):

   ```json
   {
     "role": {
       "name": "incidents_readonly_for_feedback#",
       "object_privileges": [
         {
           "name": "SAP_CAPIRE_INCIDENTS_INCIDENTS",
           "type": "TABLE",
           "privileges_with_grant_option": ["SELECT"]
         }
       ]
     }
   }
   ```

2. **Restricted runtime roles when a shared HDI container is required:** If a shared container is unavoidable, bind each microservice with a dedicated least-privilege `.hdbrole` (rather than the default container-wide runtime role) restricting `feedback-srv` to `SELECT`/`INSERT`/`UPDATE`/`DELETE` on `SOLUTION_FEEDBACK_FEEDBACK` and read-only `SELECT` on a restricted projection view of `Incidents`.

## Further reading

- [Using a shared database](https://cap.cloud.sap/docs/guides/deployment/microservices#using-a-shared-database)
- [SAP HANA HDI Cross-Container Access & Least-Privilege Roles](https://help.sap.com/docs/hana-cloud-database/sap-hana-cloud-sap-hana-database-developer-guide-for-cloud-foundry-multitarget-applications-sap-business-app-studio/enable-access-to-objects-in-another-hdi-container)

---

[Next Exercise](../04-deployment-configuration/)
