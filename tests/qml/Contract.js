.pragma library

// Made by contract.py from contracts/app_manager_ui_backend.cddl. Do not edit.
var appRow = {
    "sectionHeader": false,
    "sectionKey": "",
    "sectionLabel": "",
    "name": "",
    "moduleName": "",
    "displayName": "",
    "description": "",
    "category": "",
    "version": "",
    "installedVersion": "",
    "manifestDigest": "",
    "repositoryUrl": "",
    "repositoryLabel": "",
    "sourceKey": "",
    "installStatus": 0,
    "installStage": 0,
    "rowAction": 0,
    "notAvailableReason": 0,
    "downloadSource": 0,
    "installed": false,
    "canUninstall": false,
    "updateAvailable": false,
    "sizeBytes": "0",
    "releaseDate": "",
    "downloadReceived": "0",
    "downloadTotal": "0",
    "downloadTransport": "",
    "downloadFellBack": false,
    "signerKid": "",
    "signerFingerprint": "",
    "trustStatus": "",
    "claimedSignerName": "",
    "iconUrl": "",
    "mainQml": "",
    "errorMessage": "",
    "requestState": 0,
    "requestMessage": ""
}
var viewState = {
    "loading": false,
    "loaded": false,
    "loadError": "",
    "online": false,
    "downloadSource": "",
    "storageState": "",
    "hostVariant": "",
    "repositoriesTotal": 0,
    "enabledRepositories": 0,
    "unreachableRepositories": [],
    "categories": [],
    "visibleApps": 0,
    "totalApps": 0,
    "availableApps": 0,
    "searchText": "",
    "category": "",
    "installState": 0,
    "showUnavailable": false,
    "selectedAppName": "",
    "waitingRequests": 0,
    "requestsAvailable": false,
    "catalogState": 0,
    "catalogError": ""
}
var details = {
    "row": {},
    "dependencies": [],
    "availableVersions": []
}
var methods = {
    "appsSnapshot": [
        "limit",
        "offset"
    ],
    "cancelRequest": [
        "handle"
    ],
    "closeDetails": [],
    "getViewState": [],
    "launchApp": [
        "name"
    ],
    "manageRepositories": [],
    "refresh": [],
    "requestInstall": [
        "name",
        "object",
        "repositoryUrl",
        "storage",
        "version"
    ],
    "requestUninstall": [
        "name",
        "repositoryUrl"
    ],
    "requestUpgrade": [
        "name",
        "repositoryUrl",
        "targetVersion"
    ],
    "selectVersion": [
        "name",
        "repositoryUrl",
        "version"
    ],
    "setFilter": [
        "category",
        "installState",
        "searchText",
        "showUnavailable"
    ],
    "setOptional": [
        "name",
        "selected"
    ],
    "showDetails": [
        "name",
        "repositoryUrl"
    ]
}
var events = {
    "appsDelta": [
        "newRevision",
        "ops",
        "prevRevision"
    ],
    "changeEnded": [
        "change"
    ],
    "detailsChanged": [
        "category",
        "displayName",
        "name",
        "signerFingerprint",
        "trustStatus",
        "version"
    ],
    "loadFailed": [
        "error"
    ],
    "requestSettled": [
        "approved",
        "error",
        "handle",
        "kind",
        "name",
        "resolution",
        "version"
    ],
    "searchRequested": [
        "query"
    ],
    "viewStateChanged": [
        "availableApps",
        "catalogError",
        "catalogState",
        "categories",
        "category",
        "downloadSource",
        "enabledRepositories",
        "hostVariant",
        "installState",
        "loadError",
        "loaded",
        "loading",
        "online",
        "repositoriesTotal",
        "requestsAvailable",
        "searchText",
        "selectedAppName",
        "showUnavailable",
        "storageState",
        "totalApps",
        "unreachableRepositories",
        "visibleApps",
        "waitingRequests"
    ]
}
