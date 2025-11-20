#!/bin/bash
# Quick script used for testing, please adapt constants at the top before use.
set -e

if [ "$#" -ne 2 ]; then
    echo "Usage: $0 <project-id> <tar.gz-path>"
    exit 1
fi

PROJECT_ID="$1"
TAR_PATH="$2"

BUCKET_NAME="nixos-images-test"
IMAGE_NAME="google-compute"
VM_NAME="google-compute-instance"
ZONE="europe-west3-b"
TAR_FILENAME=$(basename "$TAR_PATH")

CREATED_BUCKET=false
UPLOADED_FILE=false
CREATED_IMAGE=false
CREATED_VM=false

cleanup() {
    echo -e "\n=== Cleaning up resources ==="
    if [ "$CREATED_VM" = true ]; then
        echo "Deleting VM instance..."
        gcloud compute instances delete "$VM_NAME" \
            --zone="$ZONE" --project="$PROJECT_ID" --quiet 2>/dev/null || true
    fi
    if [ "$CREATED_IMAGE" = true ]; then
        echo "Deleting VM image..."
        gcloud compute images delete "$IMAGE_NAME" --project="$PROJECT_ID" --quiet 2>/dev/null || true
    fi
    if [ "$UPLOADED_FILE" = true ]; then
        echo "Deleting tar.gz from bucket..."
        gsutil rm "gs://$BUCKET_NAME/$TAR_FILENAME" 2>/dev/null || true
    fi
    if [ "$CREATED_BUCKET" = true ]; then
        echo "Checking if bucket is empty..."
        if [ -z "$(gsutil ls "gs://$BUCKET_NAME" 2>/dev/null)" ]; then
            echo "Bucket is empty, deleting..."
            gsutil rb "gs://$BUCKET_NAME" 2>/dev/null || true
        else
            echo "Bucket not empty, keeping it"
        fi
    fi
}

# trap cleanup EXIT

echo -e "\n1. Checking/creating bucket: $BUCKET_NAME"
if gsutil ls -b "gs://$BUCKET_NAME" 2>/dev/null; then
    echo "Bucket already exists"
else
    echo "Creating bucket..."
    gsutil mb -p "$PROJECT_ID" "gs://$BUCKET_NAME"
    CREATED_BUCKET=true
fi

echo "Uploading $TAR_PATH to bucket..."
gsutil cp "$TAR_PATH" "gs://$BUCKET_NAME/"
UPLOADED_FILE=true

echo -e "\n3. Creating VM image from tar.gz..."
gcloud compute images delete "$IMAGE_NAME" --project="$PROJECT_ID" --quiet 2>/dev/null || true
gcloud compute images create "$IMAGE_NAME" \
    --source-uri="gs://$BUCKET_NAME/$TAR_FILENAME" \
    --project="$PROJECT_ID" \
    --guest-os-features=UEFI_COMPATIBLE
CREATED_IMAGE=true

echo -e "\n4. Starting VM instance..."
gcloud compute instances create "$VM_NAME" \
    --image="$IMAGE_NAME" \
    --machine-type=e2-micro \
    --zone="$ZONE" \
    --project="$PROJECT_ID" \
    --preemptible

CREATED_VM=true

echo -e "\n5. Waiting 60 seconds for VM to boot..."
sleep 60
echo "Getting serial port output:"
gcloud compute instances get-serial-port-output "$VM_NAME" \
    --zone="$ZONE" --project="$PROJECT_ID"

echo -e "\nDone!"
