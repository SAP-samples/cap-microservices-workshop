# Exercise 04 - Wire up everything for deployment

👉 Add production features
```sh
cds add mta,hana,xsuaa,approuter
```

This generates a bunch of files, including an `xs-security.json` for the authentication and authorization configuration of the xsuaa instance, a `.deploy/app-router` folder for serving the ui, and an `mta.yaml` as the deployment descriptor for the [multitarget application deployment](https://help.sap.com/docs/btp/sap-business-technology-platform/mta-deployment-descriptor-examples).

Take a look at the `mta.yaml`.

```yaml
...
build-parameters:
  before-all:
    - builder: custom
      commands:
        - npm ci
        - npx cds build --production
modules:
  - name: solution-srv         # Our backend application - since we have multiple, we will replace this
    type: nodejs
    path: gen/srv
    ...

  - name: solution-db-deployer # Deploying the database artifacts
    type: hdb
    path: gen/db
    ...

  - name: solution             # Serving the UIs and acting as proxy for the backend
    type: approuter.nodejs
    path: .deploy/app-router
    ...

resources:
  - name: solution-auth        # For authentication and authorization
    type: org.cloudfoundry.managed-service
    parameters:
      service: xsuaa
      service-plan: application
      path: ./xs-security.json
      config:
        xsappname: solution-${org}-${space}
        tenant-mode: dedicated
        oauth2-configuration:
          redirect-uris:
            - https://*~{app-api/app-uri}/**
    requires:
      - name: app-api
  - name: solution-db          # Our persistence
    type: com.sap.xs.hdi-container
    parameters:
      service: hana
      service-plan: hdi-shared
```

Here you see multiple modules and resources. The modules are later deployed as Cloud Foundry applications and the resources are created as service instances.

## Configure XSUAA scopes and role-templates

By default, `ProcessorService` in `@capire/incidents` does not declare a specific role, meaning any authenticated user in the BTP subaccount could process incidents if `xs-security.json` has empty `scopes` and `role-templates`.

👉 Restrict `ProcessorService` to explicit roles by creating `incidents/srv/auth.cds`:

```cds
using { ProcessorService } from './processor-service';

annotate ProcessorService with @(requires: ['processor', 'admin']);
```

👉 Update `xs-security.json` with explicit least-privilege scopes, role-templates, and role-collections (never leave `scopes` or `role-templates` empty):

```json
{
  "scopes": [
    {
      "name": "$XSAPPNAME.admin",
      "description": "Administrator access to customers, incidents, and retention management"
    },
    {
      "name": "$XSAPPNAME.processor",
      "description": "Support processor access to view and process incidents"
    },
    {
      "name": "$XSAPPNAME.feedback",
      "description": "End-user access to submit and manage own incident feedback"
    }
  ],
  "attributes": [],
  "role-templates": [
    {
      "name": "admin",
      "description": "Administrator role",
      "scope-references": [
        "$XSAPPNAME.admin"
      ],
      "attribute-references": []
    },
    {
      "name": "processor",
      "description": "Incident Processor role",
      "scope-references": [
        "$XSAPPNAME.processor"
      ],
      "attribute-references": []
    },
    {
      "name": "feedback_user",
      "description": "Feedback User role",
      "scope-references": [
        "$XSAPPNAME.feedback"
      ],
      "attribute-references": []
    }
  ],
  "role-collections": [
    {
      "name": "solution-admin",
      "description": "Solution Administrators",
      "role-template-references": [
        "$XSAPPNAME.admin"
      ]
    },
    {
      "name": "solution-processor",
      "description": "Incident Processors",
      "role-template-references": [
        "$XSAPPNAME.processor"
      ]
    },
    {
      "name": "solution-feedback-user",
      "description": "Feedback Users",
      "role-template-references": [
        "$XSAPPNAME.feedback"
      ]
    }
  ]
}
```

## Separating the apps

The generated code assumes that the current project is meant to be deployed.
It contains a `solution-srv` pointing to the solution srv folder as well as a `solution-db-deployer` that points towards the solution db folder. That's what we need to change.


👉 Remove the build command for the current project and instead add separate build commands for each of our projects
```diff
# mta.yaml
  before-all:
    - builder: custom
      commands:
        - npm ci
-       - npx cds build --production
+       - npx cds build ./shared-db --for hana --production --ws-pack
+       - npx cds build ./incidents --for nodejs --production --ws-pack
+       - npx cds build ./feedback --for nodejs --production --ws-pack
```

Notice the `--ws-pack` option: It packages dependencies during the build that are otherwise symlinks due to the npm workspaces configuration.


👉 Adjust the path reference for the db-deployer
```diff
# mta.yaml
  - name: solution-db-deployer
    type: hdb
-   path: gen/db
+   path: shared-db/gen/db
    ...
```

The `shared-db/gen` folder is created while building the shared-db project in the `before-all` steps.

👉 Instead of a single application, we want to deploy multiple, so we need to replace the `solution-srv` module with ones for incidents and feedback, using **internal Cloud Foundry routes** (`*.apps.internal`) so backend microservices are not exposed directly to the public internet (all client traffic must pass through the Application Router perimeter):
```diff
- - name: solution-srv
+ - name: incidents-srv
    type: nodejs
-   path: gen/srv
+   path: incidents/gen/srv
    parameters:
      instances: 1
      buildpack: nodejs_buildpack
+     disk-quota: 256M
+     memory: 256M
+     routes:
+       - route: ${org}-${space}-incidents-srv.apps.internal
    build-parameters:
-     builder: npm-ci
+     builder: npm
    provides:
-     - name: srv-api
+     - name: incidents-api
        properties:
-         srv-url: ${default-url}
+         srv-url: http://${org}-${space}-incidents-srv.apps.internal:8080
    requires:
      - name: solution-auth
      - name: solution-db
+     - name: solution-audit-log
```

👉 Add the additional module for feedback - it is the same as `incidents-srv`, just with `feedback` instead of `incidents`
```diff
# mta.yaml
modules:
  - name: incidents-srv
    ...

+ - name: feedback-srv
+   type: nodejs
+   path: feedback/gen/srv
+   parameters:
+     instances: 1
+     buildpack: nodejs_buildpack
+     disk-quota: 256M
+     memory: 256M
+     routes:
+       - route: ${org}-${space}-feedback-srv.apps.internal
+   build-parameters:
+     builder: npm
+   provides:
+     - name: feedback-api # required by consumers of CAP services (e.g. approuter)
+       properties:
+         srv-url: http://${org}-${space}-feedback-srv.apps.internal:8080
+   requires:
+     - name: solution-auth
+     - name: solution-db
+     - name: solution-audit-log

  - name: solution-db-deployer
    ...
```

👉 Add the SAP Audit Log Service resource to `mta.yaml` so security events and personal data mutations (annotated with `@PersonalData` in Exercise 02) are recorded automatically:
```diff
# mta.yaml
resources:
  - name: solution-auth
    ...
  - name: solution-db
    ...
+ - name: solution-audit-log
+   type: org.cloudfoundry.managed-service
+   parameters:
+     service: auditlog
+     service-plan: standard # Use 'free' in trial/sandbox subaccounts if 'standard' is not entitled
```

👉 Update the approuter destinations to point towards both applications
```diff
# mta.yaml
  - name: solution
    type: approuter.nodejs
    path: .deploy/app-router
    ...
    requires:
-      - name: srv-api
-        group: destinations
-        properties:
-          name: srv-api # must be used in xs-app.json as well
-          url: ~{srv-url}
-          forwardAuthToken: true
+      - name: incidents-api
+        group: destinations
+        properties:
+          name: incidents-api # must be used in xs-app.json as well
+          url: ~{srv-url}
+          forwardAuthToken: true
+      - name: feedback-api
+        group: destinations
+        properties:
+          name: feedback-api # must be used in xs-app.json as well
+          url: ~{srv-url}
+          forwardAuthToken: true
       - name: solution-auth
    ...
```




<details>

<summary>Your mta should now look like this</summary>

```yaml
_schema-version: 3.3.0
ID: solution
version: 1.0.0
description: ""
parameters:
  enable-parallel-deployments: true
build-parameters:
  before-all:
    - builder: custom
      commands:
        - npm ci
        - npx cds build ./shared-db --for hana --production --ws-pack
        - npx cds build ./incidents --for nodejs --production --ws-pack
        - npx cds build ./feedback --for nodejs --production --ws-pack
modules:
  - name: incidents-srv
    type: nodejs
    path: incidents/gen/srv
    parameters:
      instances: 1
      buildpack: nodejs_buildpack
      disk-quota: 256M
      memory: 256M
      routes:
        - route: ${org}-${space}-incidents-srv.apps.internal
    build-parameters:
      builder: npm
    provides:
      - name: incidents-api # required by consumers of CAP services (e.g. approuter)
        properties:
          srv-url: http://${org}-${space}-incidents-srv.apps.internal:8080
    requires:
      - name: solution-auth
      - name: solution-db
      - name: solution-audit-log

  - name: feedback-srv
    type: nodejs
    path: feedback/gen/srv
    parameters:
      instances: 1
      buildpack: nodejs_buildpack
      disk-quota: 256M
      memory: 256M
      routes:
        - route: ${org}-${space}-feedback-srv.apps.internal
    build-parameters:
      builder: npm
    provides:
      - name: feedback-api # required by consumers of CAP services (e.g. approuter)
        properties:
          srv-url: http://${org}-${space}-feedback-srv.apps.internal:8080
    requires:
      - name: solution-auth
      - name: solution-db
      - name: solution-audit-log

  - name: solution-db-deployer
    type: hdb
    path: shared-db/gen/db
    parameters:
      buildpack: nodejs_buildpack
    requires:
      - name: solution-db

  - name: solution
    type: approuter.nodejs
    path: .deploy/app-router
    parameters:
      keep-existing-routes: true
      disk-quota: 256M
      memory: 256M
    requires:
      - name: incidents-api
        group: destinations
        properties:
          name: incidents-api # must be used in xs-app.json as well
          url: ~{srv-url}
          forwardAuthToken: true
      - name: feedback-api
        group: destinations
        properties:
          name: feedback-api # must be used in xs-app.json as well
          url: ~{srv-url}
          forwardAuthToken: true
      - name: solution-auth
    provides:
      - name: app-api
        properties:
          app-protocol: ${protocol}
          app-uri: ${default-uri}

resources:
  - name: solution-auth
    type: org.cloudfoundry.managed-service
    parameters:
      service: xsuaa
      service-plan: application
      path: ./xs-security.json
      config:
        xsappname: solution-${org}-${space}
        tenant-mode: dedicated
        oauth2-configuration:
          credential-types:
            - "binding-secret"
            - "x509"
          redirect-uris:
            - https://*~{app-api/app-uri}/**
        role-collections:
          - name: 'admin (solution ${org}-${space})'
            description: 'Solution Administrators'
            role-template-references:
              - '$XSAPPNAME.admin'
          - name: 'processor (solution ${org}-${space})'
            description: 'Incident Processors'
            role-template-references:
              - '$XSAPPNAME.processor'
          - name: 'feedback_user (solution ${org}-${space})'
            description: 'Feedback Users'
            role-template-references:
              - '$XSAPPNAME.feedback'
    requires:
      - name: app-api
  - name: solution-db
    type: com.sap.xs.hdi-container
    parameters:
      service: hana
      service-plan: hdi-shared
  - name: solution-audit-log
    type: org.cloudfoundry.managed-service
    parameters:
      service: auditlog
      service-plan: standard # Use 'free' in trial/sandbox subaccounts if 'standard' is not entitled
```

</details>

## Configure for cloud

👉 Enable both the incidents and feedback app to use xsuaa, hana, and audit logging:

```sh
npm i @sap/xssec --workspace incidents
npm i @sap/xssec --workspace feedback

npm i @cap-js/hana --workspace incidents
npm i @cap-js/hana --workspace feedback

npm i @cap-js/audit-logging --workspace incidents
npm i @cap-js/audit-logging --workspace feedback
```

> **Security note — Audit & change logging:**
> `@cap-js/audit-logging` automatically logs read/write access to personal data fields marked with `@PersonalData` (configured in Exercise 02) as well as security events, writing to the console in local development and to the bound SAP Audit Log Service (`solution-audit-log`) in Cloud Foundry. For non-personal business data changes (such as incident status transitions), you can also enable `@cap-js/change-tracking`.


👉 Include the incidents and feedback ui apps in the approuter resources
```sh
mkdir .deploy/app-router/resources
cd .deploy/app-router/resources
ln -s ../../../incidents/app/incidents incidents
ln -s ../../../feedback/app/give-feedback give-feedback
cd ../../..
```

The symlink includes the frontend files as static resources to be served.

```
solution
├── .deploy
│   └── app-router
│       ├── default-env.json      <--- MUST remain gitignored (contains local XSUAA credentials)
│       ├── package.json
│       ├── resources
│       │   ├── give-feedback -> ../../../feedback/app/give-feedback
│       │   └── incidents -> ../../../incidents/app/incidents
│       └── xs-app.json
└── ...
```

> **Security note — Never commit `default-env.json`:**
> Verify that `default-env.json` is listed in your root `.gitignore` (added in Exercise 01) before running `git add` or `git commit`. `default-env.json` holds XSUAA service binding credentials (`VCAP_SERVICES`) for local hybrid testing and must never be committed to version control.

For productive scenarios, ui apps can also be included via build steps or pushed to the html5-apps-repo.

👉 Enter the destinations, perimeter authentication (`authenticationType: "xsuaa"`), central logout configuration, and HTTP security headers in `.deploy/app-router/xs-app.json`:

```json
{
  "welcomeFile": "incidents/webapp/index.html",
  "authenticationMethod": "route",
  "logout": {
    "logoutEndpoint": "/do/logout",
    "logoutPage": "/"
  },
  "responseHeaders": [
    {
      "name": "Content-Security-Policy",
      "value": "default-src 'self'; script-src 'self' https://sdk.openui5.org 'unsafe-inline'; style-src 'self' https://sdk.openui5.org 'unsafe-inline'; img-src 'self' https://sdk.openui5.org data:; font-src 'self' https://sdk.openui5.org data:; connect-src 'self' https://sdk.openui5.org; frame-ancestors 'self'; object-src 'none'; base-uri 'self'"
    },
    {
      "name": "X-Content-Type-Options",
      "value": "nosniff"
    },
    {
      "name": "X-Frame-Options",
      "value": "SAMEORIGIN"
    },
    {
      "name": "Referrer-Policy",
      "value": "strict-origin-when-cross-origin"
    }
  ],
  "routes": [
    {
      "source": "^/odata/v4/admin/(.*)$",
      "target": "/odata/v4/admin/$1",
      "destination": "incidents-api",
      "authenticationType": "xsuaa",
      "scope": "$XSAPPNAME.admin",
      "csrfProtection": true
    },
    {
      "source": "^/odata/v4/processor/(.*)$",
      "target": "/odata/v4/processor/$1",
      "destination": "incidents-api",
      "authenticationType": "xsuaa",
      "scope": [
        "$XSAPPNAME.processor",
        "$XSAPPNAME.admin"
      ],
      "csrfProtection": true
    },
    {
      "source": "^/odata/v4/feedback/(.*)$",
      "target": "/odata/v4/feedback/$1",
      "destination": "feedback-api",
      "authenticationType": "xsuaa",
      "scope": [
        "$XSAPPNAME.feedback",
        "$XSAPPNAME.processor",
        "$XSAPPNAME.admin"
      ],
      "csrfProtection": true
    },
    {
      "source": "^/(.*)$",
      "target": "$1",
      "localDir": "resources",
      "authenticationType": "xsuaa",
      "cacheControl": "no-cache, no-store, must-revalidate"
    }
  ]
}
```

> **Security highlights in `xs-app.json`:**
> - **Perimeter authentication (`authenticationMethod: "route"` + `authenticationType: "xsuaa"`):** Every route explicitly requires XSUAA authentication (and API routes enforce least-privilege scopes at the approuter perimeter in addition to CAP's backend `@requires` checks).
> - **Central session logout (`logout`):** Navigating to `/do/logout` terminates the Application Router session and triggers XSUAA single logout.
> - **HTTP security headers (`responseHeaders`):** `Content-Security-Policy` (including `frame-ancestors 'self'`) and `X-Frame-Options: SAMEORIGIN` mitigate clickjacking and script injection; `X-Content-Type-Options: nosniff` prevents MIME sniffing; `Referrer-Policy` limits referrer leakage. For production, move inline scripts out of `feedback/app/give-feedback/index.html` into external `.js` files and self-host UI5 assets so `'unsafe-inline'` and `https://sdk.openui5.org` can be removed from `script-src`.

## Summary

You now have a fully configured app ready for deployment. The payoff is in the next exercise when we deploy it to Cloud Foundry.

---

[Next Exercise](../05-deploy/)
