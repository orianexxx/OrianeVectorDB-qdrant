#!/usr/bin/env python3
"""
Create all Qdrant collections using the external HTTPS endpoint.
This script will create the three collections: watched_frames, user_images, and user_videos.
"""

import json
import ssl
import sys
from pathlib import Path

try:
    from qdrant_client import QdrantClient, models
except ImportError:
    print("❌ qdrant-client not installed. Installing...")
    import subprocess
    subprocess.check_call([sys.executable, "-m", "pip", "install", "qdrant-client"])
    from qdrant_client import QdrantClient, models

# Define the collections configurations
collections_files = [
    "collections/watched_frames.json",
    "collections/user_images.json",
    "collections/user_videos.json",
    "collections/user_frames.json",
    "collections/watched_videos.json"
]

def load_config(config_path: Path):
    """Load collection configuration from JSON file."""
    with open(config_path) as f:
        return json.load(f)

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

def create_collection_from_config(client, config, force_recreate=False):
    """Create a collection from configuration."""
    collection_name = config["collection_name"]
    vector_params = config["vector_params"]
    payload_indexes = config.get("payload_indexes", [])
    shards = config.get("shards", 1)
    segments = config.get("segments", 1)
    
    print(f"\n📦 Processing collection: {collection_name}")
    print(f"   Configuration: {shards} shards, {segments} segments")
    
    # Check if collection exists
    try:
        existing_collections = [c.name for c in client.get_collections().collections]
        if collection_name in existing_collections:
            if force_recreate:
                print(f"🔄 Deleting existing collection '{collection_name}' for recreation...")
                client.delete_collection(collection_name=collection_name)
            else:
                print(f"✅ Collection '{collection_name}' already exists.")
                # Still try to create missing indexes
                info = client.get_collection(collection_name=collection_name)
                existing_indexes = info.payload_schema.keys()
                missing_indexes = [idx for idx in payload_indexes if idx["field_name"] not in existing_indexes]
                if missing_indexes:
                    print(f"   Found {len(missing_indexes)} missing indexes, creating them...")
                    create_payload_indexes(client, collection_name, missing_indexes)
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
            shard_number=shards,
            replication_factor=1,  # Default replication factor
        )
        print(f"   Collection '{collection_name}' created successfully with {shards} shards.")
        
    except Exception as e:
        print(f"❌ Error creating collection '{collection_name}': {e}")
        return
    
    # Create payload indexes
    create_payload_indexes(client, collection_name, payload_indexes)

def create_payload_indexes(client, collection_name, payload_indexes):
    """Create payload indexes for a collection."""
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
    
    # Connect to Qdrant using HTTPS (public domain)
    qdrant_host = "qdrant.db.admin.oriane.xyz"
    
    print(f"🔗 Connecting to Qdrant at {qdrant_host}...")
    
    try:
        # Connect to Qdrant with HTTPS
        print(f"   Attempting to connect to https://{qdrant_host}...")
        client = QdrantClient(
            url=f"https://{qdrant_host}",
            https=True,
            verify=False,  # Disable SSL verification if using self-signed certs
            timeout=30,  # Increase timeout
        )
        
        # Test connection
        print("   Testing connection...")
        collections = client.get_collections()
        print(f"✅ Connected successfully! Found {len(collections.collections)} existing collections.")
        
    except Exception as e:
        print(f"❌ Could not connect to Qdrant. Error: {e}")
        print("   Trying alternative connection method...")
        try:
            # Try with different parameters
            client = QdrantClient(
                url=f"https://{qdrant_host}",
                https=True,
                verify=False,
                timeout=60,
                prefer_grpc=False,
            )
            collections = client.get_collections()
            print(f"✅ Connected successfully with alternative method! Found {len(collections.collections)} existing collections.")
        except Exception as e2:
            print(f"❌ Alternative connection also failed. Error: {e2}")
            sys.exit(1)
    
    # Create all collections from JSON files
    for collection_file in collections_files:
        try:
            config = load_config(Path(collection_file))
            create_collection_from_config(client, config)
        except Exception as e:
            print(f"❌ Error loading config from {collection_file}: {e}")
    
    # Final summary
    print("\n🎉 Collection creation process completed!")
    try:
        collections = client.get_collections()
        print(f"📈 Total collections now: {len(collections.collections)}")
        for collection in collections.collections:
            print(f"   - {collection.name}")
    except Exception as e:
        print(f"⚠️  Could not get final collections list: {e}")

if __name__ == "__main__":
    main()
