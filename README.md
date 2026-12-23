# GIS Explorer for Rabi and Zaid Crops

**Flutter Android | Agricultural GIS | Spatial Data Integration**

## Overview

GIS Explorer is a Flutter-based Android application designed to explore agricultural crop information for the Rabi and Zaid seasons.

It combines interactive maps, administrative boundary selection, spatial feature identification and crop-wise area statistics into a single mobile interface.

## Key Features

- Interactive GIS map with WMS and WFS integration.
- Rabi and Zaid crop layer selection.
- Administrative filtering by district, block and village.
- Crop-wise area statistics.
- Polygon selection and attribute identification.
- Crop legends and colour-coded thematic visualization.
- GPS-enabled current location.
- REST API integration.
- PostgreSQL/PostGIS spatial database integration.

## System Architecture

```mermaid
flowchart TD
    A[Flutter Android Application] --> B[Interactive GIS Map]
    A --> C[REST APIs]
    A --> D[GPS and Location]
    B --> E[WMS Map Layers]
    B --> F[WFS Spatial Features]
    C --> G[PostgreSQL and PostGIS]
    E --> H[Geospatial Data Services]
    F --> H
```

## Technology Stack

| Layer | Technology |
| :--- | :--- |
| Mobile Application | Flutter, Dart, Android |
| GIS Integration | WMS, WFS |
| Backend Communication | REST APIs |
| Spatial Database | PostgreSQL, PostGIS |
| Location Services | GPS |
| Visualization | Interactive Maps, Thematic Layers |

## Application Workflow

1. Select the Rabi or Zaid crop season.
2. Select the district, block or village.
3. Explore crop distribution through thematic maps.
4. Identify polygon attributes.
5. View crop-wise area statistics.
6. Locate the current position using GPS.

## Engineering Highlights

- Integration of geospatial service standards into mobile applications.
- Location-aware agricultural data exploration.
- Spatial feature identification.
- Administrative boundary-based filtering.
- Thematic map visualization.
- Mobile and spatial database integration.

## Developer

Sanghmitra Maheshwari  
Flutter Developer and Project Scientist
