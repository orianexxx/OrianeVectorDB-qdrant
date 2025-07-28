#!/bin/bash

set -e

echo "🚀 Starting Qdrant collections creation using HTTP API..."

# Use the external HTTPS endpoint with -k to ignore SSL certificate issues
QDRANT_URL="https://qdrant.db.admin.oriane.xyz"

echo "🔗 Connecting to Qdrant at $QDRANT_URL..."

# Test connection
echo "✅ Testing connection..."
if ! curl -k -s --connect-timeout 10 "$QDRANT_URL/collections" > /dev/null; then
    echo "❌ Could not connect to Qdrant at $QDRANT_URL"
    exit 1
fi

echo "✅ Connection successful!"

# Function to create a collection
create_collection() {
    local collection_name="$1"
    local vector_size="$2"
    local distance="$3"
    
    echo ""
    echo "📦 Processing collection: $collection_name"
    
    # Check if collection exists
    if curl -k -s "$QDRANT_URL/collections/$collection_name" | grep -q "Not found"; then
        echo "➕ Creating collection '$collection_name'..."
        
        # Create collection
        curl -k -s -X PUT "$QDRANT_URL/collections/$collection_name" \
            -H "Content-Type: application/json" \
            -d "{
                \"vectors\": {
                    \"size\": $vector_size,
                    \"distance\": \"$distance\"
                }
            }" > /dev/null
        
        echo "   Collection '$collection_name' created successfully."
    else
        echo "✅ Collection '$collection_name' already exists."
    fi
}

# Function to create payload index
create_payload_index() {
    local collection_name="$1"
    local field_name="$2"
    local field_type="$3"
    
    echo "➕ Creating payload index for '$field_name'..."
    
    curl -k -s -X PUT "$QDRANT_URL/collections/$collection_name/index" \
        -H "Content-Type: application/json" \
        -d "{
            \"field_name\": \"$field_name\",
            \"field_schema\": \"$field_type\"
        }" > /dev/null
    
    echo "   Index for '$field_name' created."
}

# Create watched_frames collection
create_collection "watched_frames" 512 "Cosine"
create_payload_index "watched_frames" "id" "keyword"
create_payload_index "watched_frames" "platform" "keyword"
create_payload_index "watched_frames" "video_code" "keyword"
create_payload_index "watched_frames" "created_at" "datetime"

# Create user_images collection
create_collection "user_images" 512 "Cosine"
create_payload_index "user_images" "id" "keyword"
create_payload_index "user_images" "user_id" "keyword"
create_payload_index "user_images" "image_id" "keyword"
create_payload_index "user_images" "created_at" "datetime"

# Create user_videos collection
create_collection "user_videos" 512 "Cosine"
create_payload_index "user_videos" "id" "keyword"
create_payload_index "user_videos" "user_id" "keyword"
create_payload_index "user_videos" "video_id" "keyword"
create_payload_index "user_videos" "created_at" "datetime"

# Create user_frames collection
create_collection "user_frames" 512 "Cosine"
create_payload_index "user_frames" "id" "keyword"
create_payload_index "user_frames" "user_id" "keyword"
create_payload_index "user_frames" "frame_id" "keyword"
create_payload_index "user_frames" "created_at" "datetime"

# Create watched_videos collection
create_collection "watched_videos" 512 "Cosine"
create_payload_index "watched_videos" "id" "keyword"
create_payload_index "watched_videos" "user_id" "keyword"
create_payload_index "watched_videos" "video_id" "keyword"
create_payload_index "watched_videos" "platform" "keyword"
create_payload_index "watched_videos" "created_at" "datetime"

echo ""
echo "🎉 Collection creation process completed!"

# Final summary
echo "📈 Final collections summary:"
collections_response=$(curl -k -s "$QDRANT_URL/collections")
echo "$collections_response" | python3 -c "
import sys, json
try:
    data = json.load(sys.stdin)
    if 'result' in data and 'collections' in data['result']:
        collections = data['result']['collections']
        print(f'Total collections: {len(collections)}')
        for collection in collections:
            print(f'   - {collection[\"name\"]}')
    else:
        print('Could not parse collections response')
except:
    print('Error parsing response')
"

echo ""
echo "✅ All collections have been created successfully!"
