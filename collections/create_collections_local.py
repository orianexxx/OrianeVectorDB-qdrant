#!/usr/bin/env python3
"""
Create all Qdrant collections using port forwarding to avoid SSL issues.
This script will create the three collections: watched_frames, user_images, and user_videos.
"""

import sys
import subprocess
import time
import os
import signal

try:
    from qdrant_client import QdrantClient, models
except ImportError:
    print("❌ qdrant-client not installed. Installing...")
    subprocess.check_call([sys.executable, "-m", "pip", "install", "qdrant-client"])
    from qdrant_client import QdrantClient, models

# Configuration for collections
COLLECTIONS_CONFIG = {
    "watched_frames": {
        "collection_name": "watched_frames",
        "vector_params": {
            "size": 512,
            "distance": "Cosine"
        },
        "payload_indexes": [
            {"field_name": "id", "field_schema": "keyword"},
            {"field_name": "platform", "field_schema": "keyword"},
            {"field_name": "video_code", "field_schema": "keyword"},
            {"field_name": "created_at", "field_schema": "datetime"}
        ]
    },
    "user_images": {
        "collection_name": "user_images",
        "vector_params": {
            "size": 512,
            "distance": "Cosine"
        },
        "payload_indexes": [
            {"field_name": "id", "field_schema": "keyword"},
            {"field_name": "user_id", "field_schema": "keyword"},
            {"field_name": "image_id", "field_schema": "keyword"},
            {"field_name": "created_at", "field_schema": "datetime"}
        ]
    },
    "user_videos": {
        "collection_name": "user_videos",
        "vector_params": {
            "size": 512,
            "distance": "Cosine"
        },
        "payload_indexes": [
            {"field_name": "id", "field_schema": "keyword"},
            {"field_name": "user_id", "field_schema": "keyword"},
            {"field_name": "video_id", "field_schema": "keyword"},
            {"field_name": "created_at", "field_schema": "datetime"}
        ]
    }
}

# Helper mappings
DISTANCE_MAP = {
    "COSINE": models.Distance.COSINE,
    "EUCLID": models.Distance.EUCLID,
    "DOT": models.Distance.DOT,
}

SCHEMA_TYPE_MAP = {
    "KEYWORD": models.PayloadSchemaType.KEYWORD,
    "INTEGER": models.PayloadSchemaType.INTEGER,
    "FLOAT": models.PayloadSchemaType.FLOAT,
    "GEO": models.PayloadSchemaType.GEO,
    "TEXT": models.PayloadSchemaType.TEXT,
    "BOOL": models.PayloadSchemaType.BOOL,
    "DATETIME": models.PayloadSchemaType.DATETIME,
}

def create_collection_from_config(client, config):
    """Create a collection from configuration."""
    collection_name = config["collection_name"]
    vector_params = config["vector_params"]
    payload_indexes = config.get("payload_indexes", [])
    
    print(f"\n📦 Processing collection: {collection_name}")
    
    # Check if collection exists
    try:
        existing_collections = [c.name for c in client.get_collections().collections]
        if collection_name in existing_collections:
            print(f"✅ Collection '{collection_name}' already exists.")
            return
    except Exception as e:
        print(f"❌ Error checking existing collections: {e}")
        return
    
    # Create collection
    try:
        print(f"➕ Creating collection '{collection_name}'...")
        distance_enum = DISTANCE_MAP.get(vector_params["distance"].upper())
        if not distance_enum:
            print(f"❌ Invalid distance metric: {vector_params['distance']}")
            return
        
        client.create_collection(
            collection_name=collection_name,
            vectors_config=models.VectorParams(
                size=vector_params["size"],
                distance=distance_enum,
            ),
        )
        print(f"   Collection '{collection_name}' created successfully.")
        
    except Exception as e:
        print(f"❌ Error creating collection '{collection_name}': {e}")
        return
    
    # Create payload indexes
    try:
        info = client.get_collection(collection_name=collection_name)
        existing_indexes = info.payload_schema.keys()
        
        for index_config in payload_indexes:
            field_name = index_config["field_name"]
            if field_name in existing_indexes:
                print(f"✅ Payload index for '{field_name}' already exists.")
                continue
            
            print(f"➕ Creating payload index for '{field_name}'...")
            schema_type_enum = SCHEMA_TYPE_MAP.get(index_config["field_schema"].upper())
            if not schema_type_enum:
                print(f"⚠️  Warning: Invalid schema type '{index_config['field_schema']}' for field '{field_name}'. Skipping.")
                continue
            
            client.create_payload_index(
                collection_name=collection_name,
                field_name=field_name,
                field_schema=schema_type_enum,
                wait=True,
            )
            print(f"   Index for '{field_name}' created.")
            
    except Exception as e:
        print(f"❌ Error creating payload indexes for '{collection_name}': {e}")
        return
    
    # Print collection summary
    try:
        final_info = client.get_collection(collection_name=collection_name)
        print(f"📊 Collection Summary for '{collection_name}':")
        print(f"   Vector size   : {final_info.config.params.vectors.size}")
        print(f"   Distance      : {final_info.config.params.vectors.distance}")
        print(f"   Points count  : {final_info.points_count}")
        print(f"   Payload indexes : {list(final_info.payload_schema.keys())}")
        
    except Exception as e:
        print(f"⚠️  Warning: Could not get final collection info: {e}")

def main():
    print("🚀 Starting Qdrant collections creation...")
    
    # Start port forwarding
    print("🔄 Setting up port forwarding...")
    port_forward_proc = subprocess.Popen([
        "kubectl", "port-forward", "-n", "oriane-system", 
        "service/prod-qdrant-service", "6333:6333"
    ], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    
    # Wait for port forward to be ready
    time.sleep(3)
    
    try:
        # Connect to Qdrant via localhost
        qdrant_url = "http://localhost:6333"
        print(f"🔗 Connecting to Qdrant at {qdrant_url}...")
        
        client = QdrantClient(url=qdrant_url)
        
        # Test connection
        collections = client.get_collections()
        print(f"✅ Connected successfully! Found {len(collections.collections)} existing collections.")
        
        # Create all collections
        for collection_name, config in COLLECTIONS_CONFIG.items():
            create_collection_from_config(client, config)
        
        # Final summary
        print("\n🎉 Collection creation process completed!")
        collections = client.get_collections()
        print(f"📈 Total collections now: {len(collections.collections)}")
        for collection in collections.collections:
            print(f"   - {collection.name}")
    
    except Exception as e:
        print(f"❌ Could not connect to Qdrant. Error: {e}")
        return 1
    
    finally:
        # Clean up port forward
        print("🧹 Cleaning up port forwarding...")
        port_forward_proc.terminate()
        try:
            port_forward_proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            port_forward_proc.kill()
    
    return 0

if __name__ == "__main__":
    exit_code = main()
    sys.exit(exit_code)
